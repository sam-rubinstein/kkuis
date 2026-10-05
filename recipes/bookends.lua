-- Bookends settings from the original Reddit setup post ("Also easy" manual setup),
-- for settings/bookends.lua. Built for Bookends 5.29.1 (schema 5).
-- Page number bottom-left on odd pages, bottom-right on even pages, plus a
-- thin full-width book progress bar along the bottom edge.
-- Nudges as in the post (-30,30 / 30,30), matching the approved device.

local MERRI = "./fonts/merriweather/Merriweather_24pt-Regular.ttf"
local EMPTY = { lines = {} }

return {
    set = {
        migrated = true,
        enabled = true,
        stock_bar_disabled = true,

        pos_tl = EMPTY, pos_tc = EMPTY, pos_tr = EMPTY, pos_bc = EMPTY,
        pos_bl = {
            lines = { "%page_num" },
            line_style = { [1] = "regular" },
            line_font_size = { [1] = 14 },
            line_font_face = { [1] = MERRI },
            line_page_filter = { [1] = "odd" },
            line_h_nudge = { [1] = -30 },
            line_v_nudge = { [1] = 30 },
        },
        pos_br = {
            lines = { "%page_num" },
            line_style = { [1] = "regular" },
            line_font_size = { [1] = 14 },
            line_font_face = { [1] = MERRI },
            line_page_filter = { [1] = "even" },
            line_h_nudge = { [1] = 30 },
            line_v_nudge = { [1] = 30 },
        },

        progress_bar_1 = {
            enabled = true, type = "book", style = "solid", height = 6,
            v_anchor = "bottom", margin_v = 0, margin_left = 0, margin_right = 0,
            chapter_ticks = "off",
        },
    },
}
