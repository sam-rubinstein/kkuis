-- kindle/patches/2-sui-frontlight-min.lua against a stand-in for Simple UI's
-- quick settings panel. The stand-in is built the way Simple UI builds it
-- (screens/sui_quicksettings_bar.lua): buildPanel is an upvalue of
-- patchTouchMenu, which is an upvalue of QSBar.install, and the warmth
-- buttons are closures over setWarmth and the shared nl state.

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local PATCH = here .. "/../kindle/patches/2-sui-frontlight-min.lua"

-- ── KOReader stand-ins ──────────────────────────────────────────────────────

local function class()
    local c = {}
    c.__index = c
    function c:new(o)
        o = o or {}
        setmetatable(o, self)
        if o.init then o:init() end
        return o
    end
    return c
end

local Button = class()
local HorizontalSpan = class()
local ButtonProgressWidget = class()
function ButtonProgressWidget:update() self.updates = (self.updates or 0) + 1 end
local ProgressWidget = class()
local HorizontalGroup = class()
function HorizontalGroup:resetLayout() self.reset = true end

local warnings
local plugin_patches

local function getUpValue(fn, name)
    local i = 1
    while true do
        local n, v = debug.getupvalue(fn, i)
        if not n then break end
        if n == name then return v, i end
        i = i + 1
    end
    return nil, i
end

local function install_stubs(QSBar)
    warnings = {}
    plugin_patches = {}
    package.loaded["ui/widget/button"] = Button
    package.loaded["ui/widget/horizontalspan"] = HorizontalSpan
    package.loaded["ui/widget/buttonprogresswidget"] = ButtonProgressWidget
    package.loaded["device"] = { screen = { scaleBySize = function(_, n) return n end } }
    package.loaded["logger"] = { warn = function(...) table.insert(warnings, table.concat({ ... }, " ")) end }
    package.loaded["gettext"] = function(s) return s end
    package.loaded["userpatch"] = {
        getUpValue = getUpValue,
        replaceUpValue = function(fn, i, v) debug.setupvalue(fn, i, v) end,
        registerPatchPluginFunc = function(name, fn) plugin_patches[name] = fn end,
    }
    package.loaded["screens/sui_quicksettings_bar"] = QSBar
end

-- ── Simple UI stand-in ──────────────────────────────────────────────────────

local function width_of(row)
    local w = 0
    for _, child in ipairs(row) do w = w + (child.width or 0) end
    return w
end

-- Builds a QSBar whose panel has a frontlight row and, with `warmth`, a
-- warmth row. `light` records what the buttons set.
local function fake_simpleui(warmth, max_label)
    max_label = max_label or "Max"
    local light = { fl = 10, warmth = 12 }
    local rows = {}

    local function buildPanel(touch_menu)
        local refs = { buttons = {} }
        local panel = {}

        local fl = { min = 0, max = 24, cur = light.fl }
        local function setBrightness(i)
            fl.cur = math.max(fl.min, math.min(fl.max, i))
            light.fl = fl.cur
        end
        local fl_progress = ProgressWidget:new{ width = 300 }
        rows.fl = HorizontalGroup:new{
            Button:new{ text = "−", width = 40, callback = function() setBrightness(fl.cur - 1) end },
            HorizontalSpan:new{ width = 4 }, fl_progress, HorizontalSpan:new{ width = 4 },
            Button:new{ text = "＋", width = 40, callback = function() setBrightness(fl.cur + 1) end },
            HorizontalSpan:new{ width = 4 },
            Button:new{ text = "Max", width = 50, callback = function() setBrightness(fl.max) end },
        }
        refs.fl_progress, refs.fl_state, refs.setBrightness = fl_progress, fl, setBrightness
        table.insert(panel, { rows.fl })

        if warmth then
            local nl = { min = 0, max = 24, cur = light.warmth }
            local function setWarmth(w)
                if w == nl.cur then return end
                nl.cur = math.max(nl.min, math.min(nl.max, w))
                light.warmth = nl.cur
            end
            rows.nl_progress = ButtonProgressWidget:new{ width = 300 }
            rows.nl = HorizontalGroup:new{
                Button:new{ text = "−", width = 40, callback = function() setWarmth(nl.cur - 1) end },
                HorizontalSpan:new{ width = 4 }, rows.nl_progress, HorizontalSpan:new{ width = 4 },
                Button:new{ text = "＋", width = 40, callback = function() setWarmth(nl.cur + 1) end },
                HorizontalSpan:new{ width = 4 },
                Button:new{ text = max_label, width = 50, callback = function() setWarmth(nl.max) end },
            }
            table.insert(panel, { { text = "Warmth: " .. nl.cur }, rows.nl })
        end
        return panel, refs, touch_menu
    end

    local function patchTouchMenu(touch_menu) return buildPanel(touch_menu) end
    local QSBar = {}
    function QSBar.install() return patchTouchMenu end
    return QSBar, light, rows
end

-- Loads the patch into a fresh fake Simple UI and opens the panel once.
local function open_panel(warmth, max_label)
    local QSBar, light, rows = fake_simpleui(warmth, max_label)
    install_stubs(QSBar)
    dofile(PATCH)
    assert(plugin_patches.simpleui, "patch did not register for simpleui")
    plugin_patches.simpleui()
    QSBar.install()({ show_parent = {} })
    return light, rows
end

-- ── Tests ───────────────────────────────────────────────────────────────────

local tests = {}

function tests.frontlight_row_gets_min_that_turns_the_light_off()
    local light, rows = open_panel(false)
    assert(rows.fl[1].text == "Min", "first frontlight button is " .. tostring(rows.fl[1].text))
    rows.fl[1].callback()
    assert(light.fl == 0, "frontlight is " .. light.fl)
    assert(#warnings == 0, table.concat(warnings, "; "))
end

function tests.warmth_row_gets_min_that_sets_the_coolest_light()
    local light, rows = open_panel(true)
    assert(rows.nl[1].text == "Min", "first warmth button is " .. tostring(rows.nl[1].text))
    rows.nl[1].callback()
    assert(light.warmth == 0, "warmth is " .. light.warmth)
    assert(#warnings == 0, table.concat(warnings, "; "))
end

local function button(row, text)
    for _, w in ipairs(row) do
        if w.text == text then return w end
    end
    error("no " .. text .. " button")
end

function tests.warmth_buttons_continue_from_min()
    local light, rows = open_panel(true)
    button(rows.nl, "Min").callback()
    button(rows.nl, "＋").callback()
    assert(light.warmth == 1, "warmth after Min then + is " .. light.warmth)
end

function tests.warmth_row_keeps_its_width()
    local _, rows = open_panel(true)
    assert(width_of(rows.nl) == 300 + 3 * 4 + 2 * 40 + 50,
        "warmth row is " .. width_of(rows.nl) .. " wide")
    assert((rows.nl_progress.updates or 0) > 0, "warmth steps not rebuilt at the new width")
    assert(rows.nl.reset, "warmth row layout not reset")
end

function tests.warmth_min_works_when_simpleui_labels_are_translated()
    local light, rows = open_panel(true, "Máx")
    assert(rows.nl[1]._kui_min, "no Min in front of the warmth row")
    rows.nl[1].callback()
    assert(light.warmth == 0, "warmth is " .. light.warmth)
    assert(#warnings == 0, table.concat(warnings, "; "))
end

function tests.frontlight_min_is_added_when_there_is_no_warm_light()
    local _, rows = open_panel(false)
    assert(rows.fl[1].text == "Min")
    assert(rows.nl == nil)
    assert(#warnings == 0, table.concat(warnings, "; "))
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
print(string.format("frontlight_min_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
