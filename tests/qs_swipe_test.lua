-- kindle/patches/2-sui-qs-swipe.lua against stand-ins for KOReader's top
-- menus and the Gestures plugin: every swipe down from the top strip opens
-- Simple UI's quick settings tab, including swipes that start on the left
-- or right edge, which the Gestures plugin would otherwise take for its
-- "Left/Right edge down" gestures (brightness, warmth).

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local PATCH = here .. "/../kindle/patches/2-sui-qs-swipe.lua"
local makeEnv = dofile(here .. "/fakes/qs_swipe_env.lua")

local function swipe(x, y, direction)
    return { ges = "swipe", direction = direction or "south", pos = { x = x, y = y } }
end

-- Both 10th-gen screen sizes (basic and Paperwhite), and 12th-gen Paperwhite.
-- Each behavior also runs in landscape, in the browser and in a book.
local screens = { { 600, 800 }, { 1072, 1448 }, { 1272, 1696 } }
local tests = {}

function tests.top_swipes_open_quick_settings(width, height, reader)
    for _, x in ipairs({ 0, 30, width / 3, width / 2, width - 30, width - 1 }) do
        local env = makeEnv(PATCH, width, height, reader)
        assert(env:dispatch(swipe(x, 40)), "top swipe was not handled")
        assert(#env.opened == 1 and env.opened[1]._sui_qs_panel, "Quick Actions did not open")
        assert(#env.actions == 0, "brightness or warmth changed")
        assert(#env.warnings == 0, table.concat(env.warnings, "; "))
    end
end

function tests.simpleui_parent_priority_still_opens_quick_settings(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader, { parent_first = true })
    assert(env:dispatch(swipe(30, 40)))
    assert(env:dispatch(swipe(width - 30, 40)))
    assert(#env.opened == 2 and #env.actions == 0, "parent edge gestures took the corner swipe")
    for _, tab in ipairs(env.opened) do assert(tab._sui_qs_panel) end
    assert(env:dispatch(swipe(30, height / 2)))
    assert(env:dispatch(swipe(width - 30, 40, "north")))
    assert(#env.opened == 2 and #env.actions == 2, "priority zones took a normal edge gesture")

    local disabled = makeEnv(PATCH, width, height, reader, { parent_first = true, disabled = true })
    assert(disabled:dispatch(swipe(30, 40)))
    assert(#disabled.opened == 0 and #disabled.actions == 1, "disabled panel took a parent edge gesture")
end

function tests.homescreen_forwarded_edge_swipes_open_quick_settings(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader)
    assert(env:forwardEdge(swipe(30, height * 0.1)))
    assert(env:forwardEdge(swipe(width - 30, height * 0.1)))
    assert(#env.opened == 2 and #env.actions == 0, "fullscreen forwarding lost the Quick Actions swipe")
    for _, tab in ipairs(env.opened) do assert(tab._sui_qs_panel) end
    assert(env:forwardEdge(swipe(30, height / 2)))
    assert(#env.opened == 2 and #env.actions == 1, "forwarding lost a lower edge gesture")
    for _, options in ipairs({ { disabled = true }, { no_simpleui = true }, { activation = "tap" } }) do
        local inactive = makeEnv(PATCH, width, height, reader, options)
        assert(inactive:forwardEdge(swipe(30, 40)))
        assert(#inactive.opened == 0 and #inactive.actions == 1, "forwarding swallowed an assigned gesture")
    end
end

function tests.edge_swipes_below_the_top_strip_still_work(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader)
    for _, x in ipairs({ 30, width - 30 }) do
        assert(env:dispatch(swipe(x, height / 8)))
        assert(env:dispatch(swipe(x, height / 2)))
        assert(env:dispatch(swipe(x, 40, "north")))
    end
    assert(#env.actions == 6, "edge actions lost")
    assert(#env.opened == 0, "menu opened for a lower or upward swipe")
end

function tests.taps_keep_stock_tab_selection(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader)
    assert(env:dispatch({ ges = "tap", pos = { x = 30, y = 40 } }))
    assert(env:dispatch({ ges = "tap", pos = { x = width - 30, y = 40 } }))
    assert(env.opened[1].name == "a" and env.opened[2].name == "main")
end

function tests.disabled_panel_keeps_edge_actions(width, height, reader)
    for _, options in ipairs({ { disabled = true }, { no_simpleui = true }, { activation = "tap" } }) do
        local env = makeEnv(PATCH, width, height, reader, options)
        assert(env:dispatch(swipe(30, 40)))
        assert(env:dispatch(swipe(width - 30, 40)))
        if reader or options.activation == "tap" then
            assert(#env.actions == 2, "edge action swallowed without an active panel")
            assert(#env.opened == 0)
        else
            assert(#env.actions == 0 and #env.opened == 2, "stock browser menu did not open")
            assert(env.opened[1].name == "a" and env.opened[2].name == "main")
        end
    end
end

function tests.custom_menu_zones_are_respected(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader, {
        zone = { ratio_x = 0, ratio_y = 0.05, ratio_w = 1, ratio_h = 0.2 },
    })
    assert(env:dispatch(swipe(30, height * 0.02)))
    assert(#env.opened == 0 and #env.actions == 1, "swipe outside custom menu zone was stolen")
    assert(env:dispatch(swipe(30, height * 0.2)))
    assert(env:dispatch(swipe(width - 30, height * 0.2)))
    assert(#env.opened == 2 and env.opened[1]._sui_qs_panel and env.opened[2]._sui_qs_panel)
    assert(#env.actions == 1)
end

function tests.extended_menu_zone_and_missing_gestures_work(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader, { no_gestures = true })
    assert(env:dispatch(swipe(30, 40)))
    assert(env:dispatch(swipe(width - 30, 40)))
    assert(env:dispatch(swipe(width / 2, height * 0.18)))
    assert(#env.opened == 3 and #env.actions == 0)
    for _, tab in ipairs(env.opened) do assert(tab._sui_qs_panel) end
end

function tests.resizing_and_repeated_menu_opens_do_not_duplicate_tabs(width, height, reader)
    local env = makeEnv(PATCH, width, height, reader)
    assert(env:dispatch(swipe(30, 40)))
    env.width, env.height = height, width
    env.menu:initGesListener()
    assert(env:dispatch(swipe(env.width - 30, 40)))
    assert(env:dispatch(swipe(30, 40)))
    local panels = 0
    for _, tab in ipairs(env.menu.tab_item_table) do
        if tab._sui_qs_panel then panels = panels + 1 end
    end
    assert(panels == 1, "panel injected more than once")
    assert(#env.opened == 3 and #env.actions == 0)
    for _, tab in ipairs(env.opened) do assert(tab._sui_qs_panel) end
end

-- Run every behavior for every device, orientation and menu owner.
local names = {}
for name in pairs(tests) do names[#names + 1] = name end
table.sort(names)
local passed, failed = 0, 0
for _, size in ipairs(screens) do
    for _, landscape in ipairs({ false, true }) do
        local width, height = size[1], size[2]
        if landscape then width, height = height, width end
        for _, reader in ipairs({ false, true }) do
            for _, name in ipairs(names) do
                local label = string.format("%s [%dx%d %s]", name, width, height, reader and "reader" or "browser")
                local ok, err = pcall(tests[name], width, height, reader)
                if ok then passed = passed + 1
                else failed = failed + 1; print("FAIL " .. label .. "\n    " .. tostring(err)) end
            end
        end
    end
end
print(string.format("qs_swipe_test.lua: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
