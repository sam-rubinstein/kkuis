-- KOReader core settings from the original Reddit setup post, for settings.reader.lua.

return {
    set = {
        -- File browser. Books live in a hidden folder so the Kindle's own
        -- software doesn't keep scanning files it can't read.
        show_hidden = true,
        home_dir = "/mnt/us/.books",

        -- Reaching the end of a book marks it finished, so the home screen's
        -- Clean up tile (kindle/patches/2-manga-cleanup.lua) can find it. The usual
        -- end-of-book choices still show.
        end_document_auto_mark = true,

        -- Defaults for books not opened before (each book keeps its own
        -- settings after that): View mode "page" instead of continuous, for
        -- books (crengine) and comics/PDF; comics/PDF Zoom "page" + Fit "full"
        -- (whole page) with no page crop. Without a saved Zoom, KOReader uses
        -- "content" (auto-crop), which analyses every page before showing it
        -- and makes manga page turns noticeably slower.
        copt_view_mode = 0,
        kopt_page_scroll = 0,
        kopt_zoom_mode_genus = 4,
        kopt_zoom_mode_type = 2,
        kopt_trim_page = 3,
        -- Comics/PDF: Contrast step 3 of the bottom menu (KOReader's default is
        -- 1.0, step 2) and dithering on (smoother grayscale art). KOReader
        -- only uses hardware dithering on the Kindle Scribe; every other
        -- Kindle gets the software one, which is this setting.
        kopt_contrast = 1.5,
        kopt_sw_dithering = 1,

        -- Screen ▸ Rotation ▸ Lock auto rotation
        lock_rotation = true,

        -- UI font (option added by kindle/patches/2--ui-font.lua); crengine family name.
        -- Inclusive Sans is the default; FS Me is installed from local files on request.
        ui_font_name = ui_font == "fsme" and "FS Me" or "Inclusive Sans",

        -- Default book font; static "24pt" cut of Merriweather (text optical size)
        cre_font = "Merriweather 24pt",

        -- Device ▸ Time and date ▸ 12-hour clock. KOReader's clocks and the
        -- Simple UI / Bookshelf / toolbar clocks all follow this setting.
        twelve_hour_clock = true,

        -- Taps and gestures ▸ Activate menu ▸ Auto-show bottom menu: off, so the
        -- top menu (quick settings) opens on its own; tap the bottom for that panel
        show_bottom_menu = false,

        -- Taps and gestures ▸ Links
        larger_tap_area_to_follow_links = true,
        footnote_link_in_popup = true,

        -- Sleep screen: dual-state (kindle/patches/2-dual-state-screensaver-mode.lua).
        -- Home and reading: random image from screensaver_dir (the post used the
        -- book cover while reading). The images are transparent overlays, and
        -- background "none" draws them over the page or home screen instead of
        -- filling the see-through parts with black.
        screensaver_type = "dual_state",
        dual_state_book_list_choice = "random_image",
        dual_state_book_mode_choice = "random_image",
        screensaver_img_background = "none",
        dual_state_book_list_placement = "stretch",
        dual_state_book_mode_placement = "stretch",
        screensaver_dir = "/mnt/us/.screensavers",
        -- Sleep screen ▸ Sleep screen message: off, so no "Sleeping" box over
        -- the image when sleeping from the home screen (post: "adjust to taste")
        screensaver_show_message = false,

        -- Network ▸ Restore Wi-Fi connection on resume
        auto_restore_wifi = true,
    },
}
