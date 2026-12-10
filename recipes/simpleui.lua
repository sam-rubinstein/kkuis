-- Simple UI settings from the original Reddit setup post, for settings/simpleui/sui_settings.lua.
-- Built for Simple UI 2.7.5. The file is rebuilt from scratch so leftovers from
-- earlier restores don't change the look; only bookkeeping flags are kept.

local ICONS = "/mnt/us/koreader/settings/simpleui/sui_icons/hg-"
local function I(name) return ICONS .. name .. ".svg" end

local QA_ROW = "quick_actions_row_a1b2c3"
local QA_ROW2 = "quick_actions_row_d4e5f6" -- Clean up, Insights, Battery (page 3)
local HS = "simpleui_hs_"

local set = {
    simpleui_enabled = true,
    -- Skip Simple UI's welcome screens: this setup replaces what they choose,
    -- and the installer on the Kindle closes KOReader while they'd be shown.
    simpleui_onboarding_done = true,

    -- ── Home screen layout ──────────────────────────────────────────────
    simpleui_layout = { pages = {
        { id = 1, modules = { "clock", "quote", "coverdeck", "reading_stats" } },
        { id = 2, modules = { "currently", "reading_goals", "recent" } },
        -- Page 3 copies the "To Be Read / tiles / New Books" Reddit layout,
        -- with our second tile row kept below New Books.
        { id = 3, modules = { "tbr", QA_ROW, "new_books", QA_ROW2 } },
    } },
    simpleui_qa_row_instances = { QA_ROW, QA_ROW2 },

    -- Clock
    [HS .. "clock_enabled"] = true,
    [HS .. "clock_date"] = true,
    [HS .. "clock_battery"] = false,
    [HS .. "clock_text_scale_date"] = 90,
    [HS .. "clock_item_gap"] = 80,
    [HS .. "clock_gap_pct"] = 80,

    -- Quote of the Day
    [HS .. "quote_enabled"] = true,
    [HS .. "quote_scale"] = 96,
    [HS .. "simpleui_quote_fixed_height"] = true,
    [HS .. "quote_gap_pct"] = 30,

    -- Cover Deck
    [HS .. "coverdeck_enabled"] = true,
    [HS .. "coverdeck_source"] = "recent",
    [HS .. "coverdeck_show_title"] = true,
    [HS .. "coverdeck_show_author"] = false,
    [HS .. "coverdeck_show_progress"] = true,
    [HS .. "coverdeck_show_stats"] = true,
    [HS .. "coverdeck_main_order"] = { "covers", "title", "progress", "stats" },
    [HS .. "coverdeck_stats_order"] = { "percent", "book_time", "book_days", "book_remaining" },
    [HS .. "coverdeck_show_percent"] = true,
    [HS .. "coverdeck_show_book_time"] = true,
    [HS .. "coverdeck_show_book_days"] = true,
    [HS .. "coverdeck_show_book_remaining"] = true,
    [HS .. "coverdeck_thumb_scale"] = 143,
    [HS .. "coverdeck_show_progress_badge"] = false,
    [HS .. "coverdeck_show_finished"] = false,
    [HS .. "coverdeck_gap_pct"] = 20,

    -- Reading Stats
    [HS .. "reading_stats_enabled"] = true,
    [HS .. "reading_stats_items"] = { "total_books", "streak", "today_time" },
    [HS .. "reading_stats_type"] = "list",
    [HS .. "reading_stats_gap_pct"] = 30,

    -- Currently Reading
    [HS .. "currently_enabled"] = true,
    [HS .. "currently_layout"] = "default",
    [HS .. "currently_elem_order"] = { "title", "series", "author", "progress",
                                       "book_days", "book_time", "book_remaining" },
    [HS .. "currently_show_title"] = true,
    [HS .. "currently_show_series"] = true,
    [HS .. "currently_show_author"] = true,
    [HS .. "currently_show_progress"] = true,
    [HS .. "currently_show_book_days"] = true,
    [HS .. "currently_show_book_time"] = true,
    [HS .. "currently_show_book_remaining"] = true,
    [HS .. "currently_show_description"] = false,
    [HS .. "currently_text_scale_title"] = 130,
    [HS .. "currently_text_scale_author"] = 130,
    [HS .. "currently_text_scale_series"] = 130,
    [HS .. "currently_text_scale_stats"] = 130,
    [HS .. "currently_thumb_scale"] = 96,
    [HS .. "currently_bar_style"] = "with_pct",
    [HS .. "currently_stats_style"] = "default",
    [HS .. "currently_gap_pct"] = 20,

    -- Reading Goals (targets match the screenshot; adjust to taste)
    [HS .. "reading_goals_enabled"] = true,
    simpleui_reading_goals_show_annual = true,
    simpleui_reading_goals_show_monthly = true,
    simpleui_reading_goals_show_daily = true,
    simpleui_reading_goal = 24,
    simpleui_monthly_reading_goal_secs = 8 * 3600,
    simpleui_daily_reading_goal_secs = 30 * 60,
    simpleui_reading_goals_layout = "compact",

    -- Recent Books
    [HS .. "recent_enabled"] = true,
    [HS .. "recent_thumb_scale"] = 105,
    [HS .. "recent_grid_cols"] = 5,
    [HS .. "recent_show_finished"] = true,
    [HS .. "recent_exclude_currently"] = true,
    [HS .. "recent_progress_style"] = "overlay",

    -- Page 3 height budget (PW4, 1072x1448): two cover rows plus two tile rows
    -- only just fit above the page dots. Covers at 104% nearly fill the width
    -- with thin gaps; gap_pct is the space *above* each module (100% = 41px).

    -- To Be Read: bare cover row, no frame or progress, like the picture.
    -- Hidden while the list is empty (hold a book > Add to To Be Read).
    [HS .. "tbr_enabled"] = true,
    [HS .. "tbr_thumb_scale"] = 104,
    [HS .. "tbr_grid_cols"] = 5,
    [HS .. "tbr_grid_rows"] = 1,
    [HS .. "tbr_progress_style"] = "none",
    [HS .. "tbr_show_frame"] = false,
    [HS .. "tbr_gap_pct"] = 100,

    -- New Books: same cover size as To Be Read, no frame; bar plus a
    -- "New" / "X% Read" label under each cover.
    [HS .. "new_books_enabled"] = true,
    [HS .. "new_books_show_frame"] = false,
    [HS .. "new_books_thumb_scale"] = 104,
    [HS .. "new_books_grid_cols"] = 5,
    [HS .. "new_books_progress_style"] = "bar_text",
    [HS .. "new_books_gap_pct"] = 80,

    -- Quick Actions Row 1 (between the two cover rows)
    [HS .. QA_ROW .. "_enabled"] = true,
    -- "open_bookshelf" (Library tile opens Bookshelf) comes from kindle/patches/2-sui-extra-actions.lua
    [HS .. "qa_" .. QA_ROW .. "_items"] = { "collections", "favorites", "history",
                                            "open_bookshelf", "stats_calendar", "browse_tags" },
    [HS .. QA_ROW .. "_scale"] = 100,
    [HS .. QA_ROW .. "_gap_pct"] = 80,
    [HS .. QA_ROW .. "_bg"] = "flat",  -- borderless gray tiles, as in the screenshot

    -- Quick Actions Row 2 (not in the post, under New Books): Clean up
    -- (finished books and chapters), Insights (was a nav tab) and
    -- DoctorBattery. All three come from kindle/patches/2-sui-extra-actions.lua.
    [HS .. QA_ROW2 .. "_enabled"] = true,
    [HS .. "qa_" .. QA_ROW2 .. "_items"] = { "kui_cleanup", "kui_insights", "kui_battery" },
    [HS .. QA_ROW2 .. "_scale"] = 100,
    [HS .. QA_ROW2 .. "_gap_pct"] = 80,
    [HS .. QA_ROW2 .. "_bg"] = "flat",

    -- Modules not used
    [HS .. "collections_enabled"] = false,
    [HS .. "flat_library_enabled"] = false,
    [HS .. "heatmap_enabled"] = false,
    [HS .. "action_list_enabled"] = false,

    -- ── Bars ────────────────────────────────────────────────────────────
    simpleui_topbar_enabled = true,
    simpleui_topbar_config = {
        side = { clock = "left", ram = "center", disk = "center", wifi = "right", battery = "right" },
        order_left = { "clock" },
        order_center = { "ram", "disk" },
        order_right = { "wifi", "battery" },
    },
    simpleui_topbar_size_pct = 90,
    simpleui_topbar_wifi_hide_when_off = true,

    simpleui_bar_enabled = true,
    -- Bookshelf, Suwayomi, Home, Shelfmark, Power
    -- (Suwayomi replaces the post's Rakuyomi: kindle/plugins/manga.koplugin asks the
    -- home server to download manga, like Shelfmark does for books)
    -- (Shelfmark from shelfmark.koplugin is not in the post)
    -- (The post's Insights tab is left out; so is the Catalog tab this setup
    -- used to have: books and manga come straight from Shelfmark and Suwayomi)
    simpleui_bar_tabs = { "custom_qa_1", "custom_qa_3", "homescreen", "custom_qa_4", "power" },
    simpleui_bar_mode = "both",
    simpleui_bar_style = "bare",

    simpleui_bar_navpager_enabled = false,
    simpleui_bar_pagination_visible = true,
    simpleui_hs_pagination_hidden = false,
    simpleui_bar_dotpager_always = true,
    simpleui_bar_pagination_size = "s",
    simpleui_bar_pagination_show_subtitle = false,

    -- Own layout (replaces the post's): Close book, Library (Bookshelf), Home,
    -- Airplane mode, Night mode, Sleep. close_book / open_bookshelf /
    -- airplane_toggle / sleep come from kindle/patches/2-sui-extra-actions.lua; airplane
    -- mode needs airplanemode.koplugin. "homescreen" is Simple UI's built-in Home.
    simpleui_qs_bar_enabled = true,
    simpleui_qs_bar_slots = { "close_book", "open_bookshelf", "homescreen", "airplane_toggle",
                              "night_mode", "sleep" },
    simpleui_qs_bar_frontlight = true,
    simpleui_qs_bar_warmth = true,
    simpleui_qs_bar_shape = "round",
    simpleui_qs_bar_bg = "flat",

    -- ── Custom quick actions (nav bar tabs) ─────────────────────────────
    simpleui_qa_list = { "custom_qa_1", "custom_qa_3", "custom_qa_4" },
    simpleui_qa_custom_qa_1 = { label = "Bookshelf", dispatcher_action = "toggle_bookshelf",
                                icon = I("bookshelf-03") },
    simpleui_qa_custom_qa_3 = { label = "Suwayomi", dispatcher_action = "manga_search",
                                icon = I("workout-kicking") },
    simpleui_qa_custom_qa_4 = { label = "Shelfmark", dispatcher_action = "shelfmark_open",
                                icon = I("book-download") },

    -- ── Style ▸ Icons ▸ System icons ────────────────────────────────────
    simpleui_sysicon_sui_menu = I("menu-07"),
    simpleui_sysicon_sui_search = I("search-02"),
    simpleui_sysicon_sui_back = I("arrow-up-from-dot"),
    simpleui_sysicon_sui_browse_normal = I("folder-open"),
    simpleui_sysicon_sui_browse_author = I("user-status"),
    simpleui_sysicon_sui_browse_series = I("layers-logo"),
    simpleui_sysicon_sui_browse_tags = I("tags"),
    simpleui_sysicon_sui_pager_prev = I("arrow-left-01"),
    simpleui_sysicon_sui_pager_next = I("arrow-right-01"),
    simpleui_sysicon_sui_pager_first = I("arrow-left-double"),
    simpleui_sysicon_sui_pager_last = I("arrow-right-double"),
    simpleui_sysicon_sui_navpager_prev = I("arrow-big-left-dash"),
    simpleui_sysicon_sui_navpager_next = I("arrow-big-right-dash"),
    simpleui_sysicon_sui_fc_empty = I("folder-off"),
    simpleui_sysicon_sui_tab_main = I("menu-07"),
    simpleui_sysicon_sui_tab_setting = I("settings-01"),
    simpleui_sysicon_sui_tab_tools = I("tools"),
    simpleui_sysicon_sui_tab_search = I("search-02"),
    simpleui_sysicon_sui_tab_fm_settings = I("bookshelf-02"),
    simpleui_sysicon_sui_tab_navigation = I("book-bookmark-02"),
    simpleui_sysicon_sui_tab_typeset = I("edge-style"),
    simpleui_sysicon_sui_tab_filebrowser = I("entrance-stairs"),

    -- ── Style ▸ Icons ▸ Quick action icons ──────────────────────────────
    simpleui_action_browse_authors_icon = I("book-user"),
    simpleui_action_bookmark_browser_icon = I("all-bookmark"),
    simpleui_action_frontlight_icon = I("sun-03"),
    simpleui_action_collections_icon = I("hierarchy-files"),
    simpleui_action_continue_icon = I("book-open-02"),
    simpleui_action_favorites_icon = I("award-02"),
    simpleui_action_history_icon = I("clock-04"),
    simpleui_action_homescreen_icon = I("home-12"),
    simpleui_action_home_icon = I("bookshelf-02"),
    simpleui_action_night_mode_icon = I("moon"),
    simpleui_action_power_icon = I("plug-02"),
    simpleui_action_random_document_icon = I("dice-faces-03"),
    simpleui_action_recent_icon = I("transaction-history"),
    simpleui_action_browse_series_icon = I("workflow-square-03"),
    simpleui_action_sui_settings_icon = I("settings-01"),
    simpleui_action_stats_calendar_icon = I("analytics-03"),
    simpleui_action_browse_tags_icon = I("tags"),
    simpleui_action_wifi_toggle_icon = I("wifi-02"),
}

return {
    replace = true,
    keep = {
        "simpleui_loaded_version", "simpleui_onboarding_done", "simpleui_qa_migrated_v1",
        "simpleui_settings_migrated_v2", "simpleui_settings_migrated_v3",
        "simpleui_settings_migrated_v4", "simpleui_settings_migrated_v5",
        "simpleui_settings_migrated_v6", "simpleui_settings_migrated_v7",
        "simpleui_settings_migrated_v8", "simpleui_updater_auto_check",
    },
    set = set,
    -- Old custom actions: 5 and 6 replaced by kindle/patches/2-sui-extra-actions.lua,
    -- 2 was the Catalog tab (Grimmory's OPDS catalog, no longer used).
    del = { "simpleui_qa_custom_qa_2", "simpleui_qa_custom_qa_5", "simpleui_qa_custom_qa_6" },
}
