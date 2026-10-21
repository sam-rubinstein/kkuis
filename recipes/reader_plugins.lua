-- Reading Insights fonts and Shortcuts Toolbar from the original Reddit setup post.
-- Both plugins keep their settings in settings.reader.lua.

-- Inclusive Sans stops at Bold, so its weights move one step down from FS Me.
local FS_ME = ui_font == "fsme"
local F = FS_ME and "./fonts/fs_me/FS Me-" or "./fonts/inclusivesans/InclusiveSans-"
local WEIGHT = FS_ME and { Heavy = "Heavy", Bold = "Bold", Regular = "Regular", Light = "Light" }
    or { Heavy = "Bold", Bold = "SemiBold", Regular = "Regular", Light = "Light" }
local ICON15 = "/mnt/us/koreader/icons/hugeicons15/"

local set = {}

-- ── Reading Insights ▸ Settings ▸ Fonts ─────────────────────────────────
local ri_fonts = {
    -- Reading insights
    insights_section = { "Bold", 22 },
    insights_value   = { "Heavy", 26 },
    insights_label   = { "Regular", 20 },
    insights_small   = { "Light", 15 },
    -- Book progress
    stats_section    = { "Bold", 22 },
    stats_value      = { "Heavy", 26 },
    stats_label      = { "Regular", 20 },
    stats_arrow      = { "Bold", 22 },
    -- Records
    records_value    = { "Heavy", 22 },
    records_label    = { "Bold", 20 },
    records_small    = { "Regular", 15 },
}
for key, v in pairs(ri_fonts) do
    set["reading_insights_font_name_" .. key] = F .. WEIGHT[v[1]] .. ".otf"
    set["reading_insights_font_size_" .. key] = v[2]
end

-- ── Shortcuts Toolbar (reader) ──────────────────────────────────────────
-- Shortcuts for plugins not installed (Tarot, KOReader Remote, BatteryGraph)
-- are left out. DoctorBattery's action comes from kindle/patches/2-doctorbattery-action.lua.
local shortcuts = {
    { key = "cs_home",        name = "Home",             icon = "home-12",
      action = "simpleui_go_homescreen",        label = "Simple UI: Go to Homescreen" },
    { key = "cs_bottom_menu", name = "Bottom menu",      icon = "text-font",
      action = "show_config_menu",              label = "Show bottom menu" },
    { key = "cs_style",       name = "Reading style",    icon = "edge-style",
      action = "reading_style_quick",           label = "Reading style" },
    { key = "cs_doctor",      name = "DoctorBattery",    icon = "stethoscope",
      action = "doctorbattery_show",            label = "Open DoctorBattery" },
    { key = "cs_battery",     name = "Battery stats",    icon = "automotive-battery-01",
      action = "battery_statistics",            label = "Battery statistics" },
    { key = "cs_glimpse",     name = "Glimpse",          icon = "scan-eye",
      action = "glimpse_show",                  label = "Open Glimpse" },
    { key = "cs_scrubber",    name = "Page grid",        icon = "carousel-horizontal-02",
      action = "page_scrubber_grid_action",     label = "Page Scrubber: Grid" },
    { key = "cs_annotations", name = "Book annotations", icon = "all-bookmark",
      action = "show_current_book_annotations", label = "Show current book annotations" },
    { key = "cs_insights",    name = "Book progress",    icon = "waterfall-down-03",
      action = "reading_stats_popup",           label = "Reading insights: current book progress" },
    { key = "cs_night",       name = "Night mode",       icon = "moon",
      action = "night_mode",                    label = "Toggle night mode" },
    { key = "cs_search",      name = "Fulltext search",  icon = "search-02",
      action = "fulltext_search",               label = "Fulltext search" },
}

local custom = {}
for _, s in ipairs(shortcuts) do
    custom[#custom + 1] = {
        key = s.key, name = s.name, icon_file = ICON15 .. s.icon .. ".svg",
        dispatcher_action = s.action, dispatcher_label = s.label,
    }
end
set.shortcutstoolbar_custom_shortcuts_reader = custom

-- Toolbar contents, left to right: Home, spacer, then the rest.
local enabled = { "cs_home", "spacer", "cs_bottom_menu", "cs_style", "cs_doctor", "cs_battery",
                  "cs_glimpse", "cs_scrubber", "cs_annotations", "cs_insights", "cs_night",
                  "cs_search" }
local builtin = { "font", "frontlight", "night_mode", "wifi", "bookmarks", "search", "toc",
                  "page_browser", "book_status", "time", "battery", "calendar_stats",
                  "restart", "spacer", "spacer2" }
local items, order, seen = {}, {}, {}
for _, k in ipairs(builtin) do items[k] = false end
for _, k in ipairs(enabled) do items[k] = true; order[#order + 1] = k; seen[k] = true end
for _, k in ipairs(builtin) do if not seen[k] then order[#order + 1] = k end end

local item_order = order[1]
for i = 2, #order do item_order = item_order .. "," .. order[i] end

set.shortcutstoolbar_reader = {
    enabled = true,
    icon_size = 26,
    show_book_info = true,
    show_time_and_battery = true,
    show_back_button = true,
    items = items,
    item_order = item_order,
}

-- ── Floating Dictionary ▸ Appearance ────────────────────────────────────
-- (The post's "Display mode: Minimal" no longer exists in this version.)
set.floatingdictionary_popup_style = "kobo"
set.floatingdictionary_popup_position_mode = "screen_edge"
set.floatingdictionary_card_height_ratio = 0.34
set.floatingdictionary_popup_font_size = 16
set.floatingdictionary_popup_border_thickness = 2
set.floatingdictionary_popup_border_darkness = 1

-- ── Shelfmark, Suwayomi (manga.koplugin), OPDS downloads ────────────────
-- Books are requested in Shelfmark, which saves each finished book straight
-- to .books on the Kindle and offers to open it. Manga is requested in
-- Suwayomi; the home server puts it into Grimmory, and the Kindle downloads
-- it from Grimmory's OPDS catalog.
-- Shelfmark's copy can differ from the file Grimmory keeps, so Grimmory's
-- progress sync (it matches by file hash) may not find these books.
-- Server addresses and logins come from the installer (KUI_*); without them
-- the device's are kept.
set.download_dir = "/mnt/us/.books" -- OPDS downloads (one folder for all catalogs)

local shelfmark = {
    server_url = login("SHELFMARK_URL"),
    download_dir = "/mnt/us/.books",
    auto_save = true,
}
if login("SHELFMARK_USER") and login("SHELFMARK_PASS") then
    shelfmark.username = login("SHELFMARK_USER")
    shelfmark.password = login("SHELFMARK_PASS") -- lets the plugin log in by itself
    shelfmark.remember_password = true
end

local manga = { server_url = login("SUWAYOMI_URL") }
if login("SUWAYOMI_USER") and login("SUWAYOMI_PASS") then
    manga.username = login("SUWAYOMI_USER")
    manga.password = login("SUWAYOMI_PASS")
end

-- Settings left behind by Rakuyomi, the manga plugin this setup used before.
local del = { "exlucde_source_ids_select_search" }
for key in pairs(current) do
    if type(key) == "string" and key:match("^rakuyomi_") then del[#del + 1] = key end
end

return { set = set, merge = { shelfmark = shelfmark, manga = manga }, del = del }
