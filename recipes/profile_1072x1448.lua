-- Screen profile for 1072×1448 @300dpi (Kindle 11th gen), on top of simpleui.lua.
-- The post was tuned for 1264×1680 at the same dpi, so the home screen has
-- ~14% less height. Shrinking every module to 85% keeps the post's proportions.
-- Covers follow automatically (cover size = module scale × cover scale).

local QA_ROW = "quick_actions_row_a1b2c3"
local S = 0.85
local function pct(v) return math.floor(v * S + 0.5) end

return {
    set = {
        -- Default scale for every module without its own scale.
        simpleui_hs_module_scale = pct(100),
        -- Modules the post gives their own scale.
        simpleui_hs_quote_scale = pct(96),
        ["simpleui_hs_" .. QA_ROW .. "_scale"] = pct(110),
    },
}
