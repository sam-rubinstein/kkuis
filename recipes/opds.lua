-- OPDS catalog (settings/opds.lua): Grimmory, where Shelfmark's books and
-- Suwayomi's manga end up. The address and login come from the installer
-- (KUI_GRIMMORY_URL, KUI_OPDS_*); without them the device's are kept.
-- Catalogs added on the device stay; Suwayomi's own feed, which this setup
-- used before, is removed (manga is read through Grimmory).

local function isGrimmory(s) return type(s.url) == "string" and s.url:match("/api/v1/opds/?$") end
local function isRetired(s) return type(s.url) == "string" and s.url:match("/api/opds/v1%.2/?$") end

local old = current.servers or {}
local grimmory
for _, s in ipairs(old) do
    if isGrimmory(s) then
        grimmory = {}
        for k, v in pairs(s) do grimmory[k] = v end -- login, sync state
        break
    end
end
local base = login("GRIMMORY_URL")
if base then
    grimmory = grimmory or {}
    grimmory.url = base:gsub("/+$", "") .. "/api/v1/opds"
end
if grimmory then
    grimmory.title = "Grimmory"
    grimmory.username = login("OPDS_USER") or grimmory.username
    grimmory.password = login("OPDS_PASS") or grimmory.password
end

local servers = { grimmory }
for _, s in ipairs(old) do
    if not isGrimmory(s) and not isRetired(s) then servers[#servers + 1] = s end
end

return { set = { servers = servers } }
