-- Bookshelf settings from the original Reddit setup post, for settings/bookshelf/settings.lua.
-- Built for Bookshelf 5.3.1. Font faces are bare file names, resolved through
-- KOReader's font dirs (koreader/fonts/*, /mnt/us/fonts).

local UI_FONT = ui_font == "fsme" and "FS Me-Regular.otf" or "InclusiveSans-Regular.otf"
-- Decimal escapes (not \x..): the Kindle's own Lua 5.1 reads only these.
local MEM_ICON = "\238\169\154"  -- U+EA5A codicon chip, same glyph as Simple UI's status bar
local HDD_ICON = "\239\130\160"  -- nf-fa-hdd_o

-- Colors are stored as { grey = byte }; the menu's "% black on screen" maps to
-- byte = 255 - pct * 2.55 (day mode).
local function black_pct(pct) return { grey = 255 - math.floor(pct * 255 / 100 + 0.5) } end

-- Chips. view_mode "auto" = Shelf style: Auto; unset = Default.
local function chip(id, label, source, sort, extra)
    local t = { id = id, label = label, source = source, filter = {},
                sort_priority = sort, enabled = true }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end
local BY_COUNT = { { key = "book_count", reverse = true } }
local tabs = {
    chip("all", "Home", { kind = "library" },
         { { key = "date_added", reverse = true } },
         { view_mode = "auto", list_columns = 2, list_rows = 12 }),
    chip("authors", "Authors", { kind = "authors" },
         { { key = "author_surname", reverse = false } },
         { view_mode = "auto", list_columns = 2, list_rows = 8 }),
    chip("series", "Series", { kind = "series" },
         { { key = "last_opened", reverse = true }, { key = "series_index", reverse = false } },
         { view_mode = "auto", list_columns = 2, list_rows = 8 }),
    chip("genres", "Genres", { kind = "genres" }, BY_COUNT,
         { view_mode = "auto", list_columns = 2, list_rows = 10 }),
    chip("tbr", "TBR", { kind = "collection", id = "To Be Read" },
         { { key = "date_added", reverse = true } }),
    chip("recent", "Recent", { kind = "recent" },
         { { key = "last_opened", reverse = true } }),
}

local function line(template, size, style, alignment)
    return { template = template, font_face = UI_FONT, font_size = size,
             bold = style == "bold", italic = style == "italic",
             uppercase = false, alignment = alignment or "left" }
end

return {
    set = {
        -- 📖 ▸ Edit shelf size
        bookshelf_columns = 4,
        bookshelf_rows = 4,

        -- 📖 ▸ Bookshelf chips (+ long-press chip settings)
        chip_flex_widths = true,
        chip_uppercase_labels = true,
        tabs = tabs,

        -- Settings ▸ List view
        list_lines = {
            line("%title %spacer %rating %favourite", 16, "bold"),
            line("%authors_short", 14, "italic"),
            line("%description", 14, "regular"),
            line("%bar{rel} [if:page_count]%spacer[if:book_pct]%book_pct of [/if]"
                 .. "%page_count pages[else]%book_pct[/if]", 14, "regular"),
        },

        -- Settings ▸ Text size
        chip_font_scale = 90,
        modal_tab_font_scale = 60,

        -- Settings ▸ Colors
        progress_fill = black_pct(75),
        folder_overlay_bg = black_pct(60),

        -- Settings ▸ Cover display ▸ Default folder style
        group_display_default = "ribbon",

        -- Settings ▸ Edit book detail view (+ status line)
        hero_regions = {
            status = {
                template = "%time_12h %spacer " .. MEM_ICON .. "%sysused " .. HDD_ICON
                    .. "%disk [if:connected]%wifi_icon[/if] %batt_icon%batt",
                font_face = UI_FONT, font_size = 14, bold = false, uppercase = false,
                alignment = "left",
            },
            title = {
                template = "%title", font_face = "ChareInk-Regular.ttf", font_size = 30,
                bold = false, uppercase = false, alignment = "left",
            },
            author = {
                template = "%authors_short", font_face = "Caveat-Regular.ttf", font_size = 22,
                bold = false, uppercase = false, alignment = "left",
            },
            metadata = {
                template = "[if:series]%series_name[if:series_num] / #%series_num[/if][/if]",
                font_face = UI_FONT, font_size = 12, bold = false, uppercase = false,
                alignment = "left",
            },
            description = {
                template = "[if:rating]%rating \194\183 [/if]%description",
                font_face = UI_FONT, font_size = 14, bold = false, alignment = "left",
            },
            progress = {
                template = "%book_pct %bar [if:book_time_left]%book_time_left[/if]",
                font_face = UI_FONT, font_size = 12, bold = true, uppercase = false,
                alignment = "left", bar_style = "rounded", bar_height = 70,
            },
            tags = { disabled = true },
            rating = { disabled = true },
        },

        -- Settings ▸ Cover display
        progress_bar_enabled = true,
        progress_bookmark_enabled = true,
        progress_badge_style = "bookmark",
        show_series_num = "always",
        show_fav_badge = true,
        open_cover_effect = true,

        -- Settings ▸ Bookshelf UI font
        bookshelf_ui_font = UI_FONT,

        -- Settings ▸ Micro modules
        micro_in_start_menu = true,
        micro_in_hero = true,
        micro_fullscreen_button = true,

        -- Settings ▸ Start menu
        start_menu_position = "left",

        -- Settings ▸ Behavior
        hero_area_mode = "micro_modules",
        expanded_tap_action = "open_double",
        tap_to_open_double = true,
        shelf_page_animation = "off",
        start_menu_animation = "off",
        show_close_msg = true,
    },
    del = { "micro_modules_placement" },
}
