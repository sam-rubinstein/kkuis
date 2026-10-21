-- Progress sync (settings/kosync.lua). This setup used to point it at
-- Grimmory's KOReader sync API (<Grimmory>/api/koreader); Grimmory is no
-- longer used, so that server and its login are removed. A sync server set
-- up on the device by hand is left alone, as are the other sync options.

local settings = current.settings
if type(settings) ~= "table" or type(settings.custom_server) ~= "string"
        or not settings.custom_server:match("/api/koreader/?$") then
    return {}
end

local kept = {}
for k, v in pairs(settings) do kept[k] = v end
kept.custom_server, kept.username, kept.userkey = nil, nil, nil

return { set = { settings = kept } }
