-- OPDS catalog list (settings/opds.lua). This setup no longer uses an OPDS
-- catalog: books come from Shelfmark and manga from Suwayomi, straight to the
-- Kindle. Catalogs it added before are removed (Grimmory, and Suwayomi's own
-- feed from before that); catalogs added on the device stay.

local function isOurs(s)
    return type(s.url) == "string"
        and (s.url:match("/api/v1/opds/?$")       -- Grimmory
          or s.url:match("/api/opds/v1%.2/?$"))   -- Suwayomi's feed
end

local servers = {}
for _, s in ipairs(current.servers or {}) do
    if not isOurs(s) then servers[#servers + 1] = s end
end

return { set = { servers = servers } }
