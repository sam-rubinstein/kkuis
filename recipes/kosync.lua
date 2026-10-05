-- Progress sync (settings/kosync.lua) against Grimmory's KOReader sync API.
-- The installer passes Grimmory's address (KUI_GRIMMORY_URL) and the login:
-- the username and its key (MD5 of the password, what KOReader stores) as
-- KUI_SYNC_USER / KUI_SYNC_KEY. Without them the device's are kept.
-- KOReader only falls back to its defaults when the whole table is missing,
-- so its other defaults are written out here too.
-- auto_sync is left alone (off when missing): on Kindle it only works with
-- Wi-Fi set to turn itself on (book open/close, wake). Turning it on in the
-- menu sets both.

local base = login("GRIMMORY_URL")
local settings = {
    custom_server = base and (base:gsub("/+$", "") .. "/api/koreader"), -- else keep the device's
    checksum_method = 0, -- Binary: Grimmory matches books by file hash
    sync_forward = 1,    -- prompt
    sync_backward = 3,   -- disabled
}
if login("SYNC_USER") and login("SYNC_KEY") then
    settings.username = login("SYNC_USER")
    settings.userkey = login("SYNC_KEY")
end

return { merge = { settings = settings } }
