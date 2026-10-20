-- kindle/plugins/manga.koplugin as KOReader runs it, with stand-ins for
-- KOReader's widgets and a fake Suwayomi server behind the HTTP layer:
-- asking for chapters queues the ones the server lacks, saves them all to
-- the download folder once the server has them, and offers to open the
-- first. The background download goes through the plugin's own subprocess
-- code, run in-process here.

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local PLUGIN = here .. "/../kindle/plugins/manga.koplugin"
package.path = PLUGIN .. "/?.lua;" .. package.path

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
-- os.execute succeeded (Lua 5.3+ returns true, LuaJIT returns 0).
local function sh(cmd) local r = os.execute(cmd) return r == true or r == 0 end

-- ── KOReader stand-ins ──────────────────────────────────────────────────────

local function class()
    local c = {}
    c.__index = c
    function c:new(o) return setmetatable(o or {}, self) end
    function c:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
    return c
end

local shown, scheduled, opened = {}, {}, {}
local UIManager = {}
function UIManager.show(_, w) shown[#shown + 1] = w end
function UIManager.close() end
function UIManager.forceRePaint() end
function UIManager.scheduleIn(_, _s, fn) scheduled[#scheduled + 1] = fn end

local Menu = class()
function Menu.switchItemTable() end

local settings_store = {}
_G.G_reader_settings = {
    readSetting = function(_, k) return settings_store[k] end,
    saveSetting = function(_, k, v) settings_store[k] = v end,
}

-- JSON stand-in: tables pass through a registry (everything is in-process).
local registry = {}
local rapidjson = { null = {} }
function rapidjson.encode(t) registry[#registry + 1] = t; return "#" .. #registry end
function rapidjson.decode(s) return registry[tonumber(s:match("^#(%d+)$"))] end

-- The plugin's subprocess helper, run in-process.
local pipe = {}
local ffiutil = {
    template = function(s, ...)
        local args = { ... }
        return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
    end,
    runInSubProcess = function(fn) fn(1, 1); return 1, 1 end,
    writeToFD = function(_fd, data) pipe[#pipe + 1] = data; return true end,
    isSubProcessDone = function() return true end,
    readAllFromFD = function() return table.remove(pipe, 1) end,
}

package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = ffiutil
package.loaded["rapidjson"] = rapidjson
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/widget/menu"] = Menu
for _i, name in ipairs({ "ui/widget/confirmbox", "ui/widget/infomessage", "ui/widget/inputdialog",
        "ui/widget/multiconfirmbox", "ui/widget/multiinputdialog", "ui/widget/textviewer" }) do
    package.loaded[name] = class()
end
package.loaded["ui/widget/container/widgetcontainer"] = class()
package.loaded["dispatcher"] = { registerAction = function() end }
package.loaded["ui/network/manager"] = { runWhenOnline = function(_, fn) fn() end }
package.loaded["ui/trapper"] = {
    wrap = function(_, fn) fn() end,
    dismissableRunInSubprocess = function(_, task) return true, task() end,
}
package.loaded["logger"] = { warn = function() end, err = function() end }
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, what)
        local mode = sh("test -d " .. quote(path)) and "directory"
            or sh("test -f " .. quote(path)) and "file" or nil
        if what == "mode" then return mode end
        return mode and { mode = mode }
    end,
    currentdir = function() return "." end,
}
package.loaded["util"] = {
    makePath = function(p) return sh("mkdir -p " .. quote(p)) end,
    trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end,
    htmlToPlainTextIfHtml = function(s) return s end,
}
package.loaded["apps/filemanager/filemanager"] = {}
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return nil end }
package.loaded["apps/reader/readerui"] = { showReader = function(_, path) opened[#opened + 1] = path end }

-- ── A fake Suwayomi server behind LuaSocket ─────────────────────────────────

local server = { chapters = {}, enqueued = {} }

local function reply(t) return rapidjson.encode(t) end

local http = { TIMEOUT = 60 }
function http.request(reqt)
    local body, headers = "", {}
    local id = reqt.url:match("/api/v1/chapter/(%d+)/download$")
    if id then
        local c = server.chapters[tonumber(id)]
        if not (c and c.downloaded) then return 1, 404, {} end
        body = "cbz of " .. id
        headers["content-disposition"] = 'attachment; filename="' .. c.file .. '"'
    else
        local payload = rapidjson.decode(reqt.source())
        if payload.query:find("enqueueChapterDownloads", 1, true) then
            for _i, cid in ipairs(payload.variables.ids) do server.enqueued[#server.enqueued + 1] = cid end
            body = reply({ data = { enqueueChapterDownloads = { downloadStatus = { state = "STARTED" } } } })
        elseif payload.query:find("chapter(id:", 1, true) then -- read next: which manga
            local known = server.chapters[payload.variables.id]
            body = reply({ data = { chapter = known and { id = payload.variables.id, mangaId = 1 } } })
        elseif payload.query:find("manga(id:", 1, true) then -- read next: its chapters
            local nodes = {}
            for cid, c in pairs(server.chapters) do
                nodes[#nodes + 1] = { id = cid, name = "Ch. " .. c.number, chapterNumber = c.number,
                    isDownloaded = c.downloaded or false, sourceOrder = cid }
            end
            body = reply({ data = { manga = { id = 1, title = "Medalist", chapters = { nodes = nodes } } } })
        else -- the saver's status check
            local nodes = {}
            for _i, cid in ipairs(payload.variables.ids) do
                nodes[#nodes + 1] = { id = cid, isDownloaded = server.chapters[cid].downloaded or false }
            end
            body = reply({ data = { chapters = { nodes = nodes }, downloadStatus = { queue = {} } } })
        end
    end
    if reqt.sink then reqt.sink(body); reqt.sink(nil) end
    return 1, 200, headers
end
package.loaded["socket.http"] = http
package.loaded["ssl.https"] = { TIMEOUT = 60 }
package.loaded["ltn12"] = {
    source = { string = function(s) return function() local v = s; s = nil; return v end end },
    sink = {
        table = function(t) return function(c) if c then t[#t + 1] = c end return 1 end end,
        file = function(fh) return function(c) if c then fh:write(c) else fh:close() end return 1 end end,
    },
}
package.loaded["mime"] = { b64 = function(s) return s end }
package.loaded["socket"] = { try = function(...) return ... end }
package.loaded["socket.url"] = { parse = function() return { scheme = "http", host = "suwayomi.local" } end }

-- ── Setup ───────────────────────────────────────────────────────────────────

local dir = os.tmpname()
os.remove(dir)
settings_store.download_dir = dir .. "/books" -- created by the plugin
settings_store.manga = { server_url = "http://suwayomi.local" }

local Manga = dofile(PLUGIN .. "/main.lua")
local plugin = setmetatable({ path = PLUGIN, ui = { menu = { registerToMainMenu = function() end } } },
    { __index = Manga })
plugin:init()

-- Runs `rounds` rounds of scheduled callbacks (as time passes); with no
-- count, until nothing is scheduled any more.
local function run_scheduled(rounds)
    for _round = 1, rounds or 50 do
        if #scheduled == 0 then return end
        local due = scheduled
        scheduled = {}
        for _i, fn in ipairs(due) do fn() end
    end
    if not rounds then error("scheduled work never ends") end
end

local function last_shown() return shown[#shown] end

local function exists(path)
    local fh = io.open(path, "rb")
    if fh then fh:close() return true end
    return false
end

-- ── Tests ───────────────────────────────────────────────────────────────────

local tests = {}

function tests.asked_chapters_are_saved_here_and_offered_to_open()
    server.chapters[10] = { downloaded = true, number = 1, file = "Medalist - Ch. 1.cbz" }
    server.chapters[11] = { downloaded = false, number = 2, file = "Medalist - Ch. 2.cbz" }
    local chapters = {
        { id = 10, name = "Ch. 1", chapterNumber = 1, isDownloaded = true },
        { id = 11, name = "Ch. 2", chapterNumber = 2, isDownloaded = false },
    }
    local state = { manga = { id = 1, title = "Medalist", inLibrary = true }, chapters = chapters,
        src = { name = "MangaFire" }, queued = {} }
    plugin:push("Medalist", {})
    state.page = plugin.current

    plugin:confirmDownload(state, chapters, "the latest 2 chapters")
    local confirm = last_shown()
    assert(confirm.ok_callback, "no confirmation shown")
    assert(confirm.text:find("saved to this device", 1, true), confirm.text)
    confirm.ok_callback()
    assert(#server.enqueued == 1 and server.enqueued[1] == 11,
        "queued on the server: " .. table.concat(server.enqueued, ","))

    run_scheduled(5) -- chapter 1 is saved; chapter 2 is still downloading
    assert(exists(dir .. "/books/Medalist - Ch. 1.cbz"), "chapter 1 not saved")
    assert(not exists(dir .. "/books/Medalist - Ch. 2.cbz"))
    assert(#scheduled > 0, "stopped checking for chapter 2")

    server.chapters[11].downloaded = true
    run_scheduled()
    assert(exists(dir .. "/books/Medalist - Ch. 2.cbz"), "chapter 2 not saved")

    local offer = last_shown()
    assert(offer.text and offer.text:find("Saved 2 chapters of “Medalist”", 1, true), tostring(offer.text))
    offer.ok_callback()
    assert(opened[1] == dir .. "/books/Medalist - Ch. 1.cbz", "opened: " .. tostring(opened[1]))
    assert(settings_store.manga.saved["10"] and settings_store.manga.saved["11"], "not remembered")
end

function tests.chapters_on_this_device_are_not_asked_for_again()
    local chapters = {
        { id = 10, name = "Ch. 1", chapterNumber = 1, isDownloaded = true },
        { id = 11, name = "Ch. 2", chapterNumber = 2, isDownloaded = true },
        { id = 12, name = "Ch. 3", chapterNumber = 3, isDownloaded = true },
    }
    local state = { manga = { id = 1, title = "Medalist", inLibrary = true }, chapters = chapters,
        src = { name = "MangaFire" }, queued = {} }
    local subtitle = plugin:mangaSubtitle(state)
    assert(subtitle:find("2 on this device", 1, true), subtitle)
    local items = plugin:mangaItems(state)
    assert(items[2].mandatory == "1 new", tostring(items[2].mandatory))
end

function tests.read_next_gets_the_following_chapter_from_suwayomi()
    local bridge = package.loaded["kindle_ui_manga"]
    assert(bridge, "no bridge for the manga patch")
    server.chapters[12] = { downloaded = false, number = 3, file = "Medalist - Ch. 3.cbz" }
    server.chapters[13] = { downloaded = true, number = 4, file = "Medalist - Ch. 4.cbz" }
    local ch2 = settings_store.manga.saved["11"]

    local nxt, err = bridge.findNext(ch2, "Medalist", 2)
    assert(nxt and nxt.id == 12 and not nxt.isDownloaded, tostring(err or (nxt and nxt.id)))
    local res = bridge.queue(nxt)
    assert(res.ok, tostring(res.error))
    assert(server.enqueued[#server.enqueued] == 12, "not queued on the server")
    server.chapters[12].downloaded = true
    run_scheduled()
    assert(exists(dir .. "/books/Medalist - Ch. 3.cbz"), "queued chapter not saved")
    assert(last_shown().text:find("Saved a chapter of “Medalist”", 1, true), tostring(last_shown().text))

    -- One the server already has: downloaded right away by the patch.
    nxt = bridge.findNext(settings_store.manga.saved["12"], "Medalist", 3)
    assert(nxt and nxt.id == 13 and nxt.isDownloaded, "next after 3: " .. tostring(nxt and nxt.id))
    local part = dir .. "/books/.kui-next.cbz"
    assert(bridge.download(nxt.id, part).ok, "download failed")
    bridge.remember(nxt.id, part)
    assert(settings_store.manga.saved["13"] == part, "not remembered")
end

-- ── Runner ──────────────────────────────────────────────────────────────────

local names = {}
for name in pairs(tests) do table.insert(names, name) end
table.sort(names) -- the second test builds on the first one's saved files
local failed = 0
for _, name in ipairs(names) do
    local ok, err = pcall(tests[name])
    if ok then print("ok   " .. name)
    else failed = failed + 1; print("FAIL " .. name .. "\n    " .. tostring(err)) end
end
os.execute("rm -rf " .. quote(dir))
print(string.format("manga_plugin_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
