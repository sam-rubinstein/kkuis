-- 2-column-separator.lua
-- Draws a vertical separator line between the two columns in two-column mode.
--
-- INSTALL: place this file in "<koreader_dir>/patches/" folder and restart KOReader.
-- CONFIGURE: change SEP_WIDTH and SEP_COLOR below to your taste.

-- LICENSE: AGPL-3.0

-- ─────────────────────────────────────────────────────────────────────────────
local SEP_WIDTH     = 2   -- line thickness in pixels (1, 2, 3 etc)
local SEP_COLOR     = 160 -- 0 = black, 255 = white, 128 = mid-gray
-- ─────────────────────────────────────────────────────────────────────────────

local Blitbuffer    = require("ffi/blitbuffer")
local ReaderView    = require("apps/reader/modules/readerview")

local _orig_paintTo = ReaderView.paintTo

ReaderView.paintTo  = function(self, bb, x, y)
    _orig_paintTo(self, bb, x, y)

    -- Only draw in dual-page (two-column) mode.
    if not self.ui or not self.ui.document then return end
    if not self.ui.document.getVisiblePageCount then return end
    if self.ui.document:getVisiblePageCount() ~= 2 then return end

    -- ── Geometry ──────────────────────────────────────────────────────────────
    local view_x = self.dimen and self.dimen.x or 0
    local view_y = self.dimen and self.dimen.y or 0
    local view_w = self.dimen and self.dimen.w or bb:getWidth()
    local view_h = self.dimen and self.dimen.h or bb:getHeight()

    -- ── Header / footer offsets ───────────────────────────────────────────────
    local header_h = 0
    local footer_h = 0

    local view = self.ui.view -- ReaderView instance (same as self here)
    if view and view.header and view.header.visible then
        local ok, h = pcall(function() return view.header:getHeight() end)
        if ok and h then header_h = h end
    end
    if view and view.footer and view.footer.visible then
        local ok, h = pcall(function() return view.footer:getHeight() end)
        if ok and h then footer_h = h end
    end

    -- ── Document text margins ─────────────────────────────────────────────────
    local margin_top    = 0
    local margin_bottom = 0
    local ok, margins   = pcall(function()
        return self.ui.document:getPageMargins()
    end)
    if ok and margins then
        margin_top    = margins.top or 0
        margin_bottom = margins.bottom or 0
    end

    -- ── Final line coordinates ────────────────────────────────────────────────
    local sep_x = view_x + math.floor(view_w / 2) - math.floor(SEP_WIDTH / 2)
    local line_y = view_y + header_h + margin_top
    local line_h = view_h - header_h - footer_h - margin_top - margin_bottom

    if line_h <= 0 then return end

    local color = Blitbuffer.Color8(SEP_COLOR)
    bb:paintRect(sep_x, line_y, SEP_WIDTH, line_h, color)
end