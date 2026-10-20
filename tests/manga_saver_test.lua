-- kindle/plugins/manga.koplugin/manga_saver.lua: saving chapters that the
-- Suwayomi server downloads to this device, against a fake server and a
-- real temp folder. Background work runs right away here; on the Kindle it
-- runs in a subprocess.

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
package.path = here .. "/../kindle/plugins/manga.koplugin/?.lua;" .. package.path

package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = {
    template = function(s, ...)
        local args = { ... }
        return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
    end,
}

local Saver = require("manga_saver")

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local s = fh:read("a")
    fh:close()
    return s
end

local function exists(path) return readFile(path) ~= nil end

-- A fake Suwayomi server: chapters[id] = { downloaded = bool, failed = bool,
-- name = file name }. `broken[id]` = downloads of it that fail first.
local function fakeServer()
    local server = { chapters = {}, broken = {}, need_login = false, downloads = 0 }
    function server:gql(_query, vars)
        if self.need_login then return { ok = false, need_login = true, error = "Login required" } end
        local nodes, queue = {}, {}
        for _i, id in ipairs(vars.ids) do
            local c = self.chapters[tonumber(id)]
            if c then
                nodes[#nodes + 1] = { id = tonumber(id), isDownloaded = c.downloaded or false }
                if c.failed then queue[#queue + 1] = { state = "ERROR", chapter = { id = tonumber(id) } } end
            end
        end
        return { ok = true, data = { chapters = { nodes = nodes }, downloadStatus = { queue = queue } } }
    end
    function server:downloadChapter(id, path)
        id = tonumber(id)
        self.downloads = self.downloads + 1
        if (self.broken[id] or 0) > 0 then
            self.broken[id] = self.broken[id] - 1
            return { ok = false, error = "connection reset" }
        end
        local fh = assert(io.open(path, "wb"))
        fh:write("cbz of " .. id)
        fh:close()
        return { ok = true, name = self.chapters[id].name }
    end
    return server
end

-- A saver over a fresh temp folder. Returns the saver and what it did.
local function setup(opts)
    opts = opts or {}
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir " .. dir))
    local seen = { notes = {}, offers = {}, scheduled = {}, saves = 0, dir = dir, clock = 1000 }
    seen.server = fakeServer()
    seen.saved = {}
    local saver = Saver.new{
        api = function() return seen.server end,
        dir = function() return dir end,
        file = opts.file,
        saved = seen.saved,
        save_settings = function() seen.saves = seen.saves + 1 end,
        schedule = function(seconds, fn) seen.scheduled[#seen.scheduled + 1] = { seconds = seconds, fn = fn } end,
        run = function(task, done) done(task()) end,
        notify = function(text) seen.notes[#seen.notes + 1] = text end,
        offer = function(title, paths, failed)
            seen.offers[#seen.offers + 1] = { title = title, paths = paths, failed = failed }
        end,
        now = function() return seen.clock end,
    }
    return saver, seen
end

local function teardown(seen) os.execute("rm -rf " .. seen.dir) end

-- Runs the scheduled callbacks (as UIManager would once their time comes).
local function tick(seen)
    local due = seen.scheduled
    seen.scheduled = {}
    for _i, s in ipairs(due) do s.fn() end
end

local function ch(id, number) return { id = id, chapterNumber = number, name = "Ch. " .. number } end

-- ── Tests ───────────────────────────────────────────────────────────────────

local tests = {}

function tests.saves_a_chapter_once_the_server_has_it()
    local saver, seen = setup()
    seen.server.chapters[132] = { name = "Medalist - Ch. 53.cbz" }
    saver:watch("Medalist", { ch(132, 53) })
    tick(seen)
    assert(next(seen.saved) == nil, "saved before the server had it")
    assert(#seen.scheduled == 1, "no next check scheduled")

    seen.server.chapters[132].downloaded = true
    tick(seen)
    local path = seen.dir .. "/Medalist - Ch. 53.cbz"
    assert(readFile(path) == "cbz of 132", "not saved to " .. path)
    assert(seen.saved["132"] == path, tostring(seen.saved["132"]))
    assert(seen.saves > 0, "settings not saved")
    assert(saver:isSaved(132) == path, "isSaved")
    assert(#seen.offers == 1 and seen.offers[1].title == "Medalist", "no offer to open")
    assert(seen.offers[1].paths[1] == path)
    assert(not exists(seen.dir .. "/.manga-132.part"), "temp file left")
    assert(#seen.scheduled == 0, "keeps checking after everything was saved")
    teardown(seen)
end

function tests.saves_chapters_already_on_the_server_in_reading_order()
    local saver, seen = setup()
    seen.server.chapters[11] = { downloaded = true, name = "S - 1.cbz" }
    seen.server.chapters[12] = { downloaded = true, name = "S - 2.cbz" }
    seen.server.chapters[13] = { downloaded = true, name = "S - 3.cbz" }
    saver:watch("S", { ch(11, 1), ch(12, 2), ch(13, 3) })
    tick(seen)
    assert(#seen.offers == 1, "offers: " .. #seen.offers)
    local paths = seen.offers[1].paths
    assert(#paths == 3, "saved " .. #paths)
    assert(paths[1] == seen.dir .. "/S - 1.cbz" and paths[3] == seen.dir .. "/S - 3.cbz", "order")
    assert(seen.offers[1].failed == 0)
    teardown(seen)
end

function tests.filing_hook_decides_where_the_chapter_ends_up()
    local filed_dir
    local saver, seen = setup{
        file = function(path)
            local target = filed_dir .. "/filed.cbz"
            assert(os.rename(path, target))
            return target
        end,
    }
    filed_dir = seen.dir
    seen.server.chapters[5] = { downloaded = true, name = "x.cbz" }
    saver:watch("X", { ch(5, 1) })
    tick(seen)
    assert(seen.saved["5"] == seen.dir .. "/filed.cbz", tostring(seen.saved["5"]))
    assert(seen.offers[1].paths[1] == seen.dir .. "/filed.cbz")
    teardown(seen)
end

function tests.chapter_that_fails_on_the_server_is_reported()
    local saver, seen = setup()
    seen.server.chapters[1] = { downloaded = true, name = "a.cbz" }
    seen.server.chapters[2] = { failed = true }
    saver:watch("M", { ch(1, 1), ch(2, 2) })
    tick(seen)
    assert(#seen.offers == 1 and #seen.offers[1].paths == 1, "offer for the saved one")
    assert(seen.offers[1].failed == 1, "failed count " .. tostring(seen.offers[1].failed))
    teardown(seen)
end

function tests.nothing_saved_says_so()
    local saver, seen = setup()
    seen.server.chapters[2] = { failed = true }
    saver:watch("M", { ch(2, 2) })
    tick(seen)
    assert(#seen.offers == 0, "offer without a file")
    assert(#seen.notes == 1 and seen.notes[1]:find("M", 1, true), tostring(seen.notes[1]))
    teardown(seen)
end

function tests.gives_up_after_two_hours_without_progress()
    local saver, seen = setup()
    seen.server.chapters[3] = { name = "c.cbz" }
    saver:watch("M", { ch(3, 1) })
    tick(seen)
    assert(#seen.scheduled == 1)
    seen.clock = seen.clock + 2 * 60 * 60 + 1
    tick(seen)
    assert(#seen.scheduled == 0, "still checking")
    assert(#seen.notes == 1, "no message")
    teardown(seen)
end

function tests.login_problem_stops_and_says_so()
    local saver, seen = setup()
    seen.server.chapters[3] = { name = "c.cbz" }
    seen.server.need_login = true
    saver:watch("M", { ch(3, 1) })
    tick(seen)
    assert(#seen.scheduled == 0, "still checking")
    assert(#seen.notes == 1 and seen.notes[1]:lower():find("log in", 1, true), tostring(seen.notes[1]))
    teardown(seen)
end

function tests.download_errors_are_retried_then_reported()
    local saver, seen = setup()
    seen.server.chapters[4] = { downloaded = true, name = "d.cbz" }
    seen.server.broken[4] = 1
    saver:watch("M", { ch(4, 1) })
    tick(seen) -- first try fails
    assert(not exists(seen.dir .. "/.manga-4.part"), "temp file left")
    tick(seen) -- second works
    assert(seen.saved["4"], "not saved on retry")

    local saver2, seen2 = setup()
    seen2.server.chapters[4] = { downloaded = true, name = "d.cbz" }
    seen2.server.broken[4] = 99
    saver2:watch("M", { ch(4, 1) })
    for _i = 1, 5 do tick(seen2) end
    assert(seen2.server.downloads == 3, "tries: " .. seen2.server.downloads)
    assert(#seen2.scheduled == 0, "still trying")
    assert(#seen2.notes == 1, "no message")
    teardown(seen)
    teardown(seen2)
end

function tests.a_chapter_watched_twice_is_saved_once()
    local saver, seen = setup()
    seen.server.chapters[6] = { name = "e.cbz" }
    saver:watch("M", { ch(6, 1) })
    saver:watch("M", { ch(6, 1) })
    seen.server.chapters[6].downloaded = true
    tick(seen)
    assert(seen.server.downloads == 1, "downloads: " .. seen.server.downloads)
    teardown(seen)
end

function tests.deleted_file_is_no_longer_saved()
    local saver, seen = setup()
    seen.server.chapters[7] = { downloaded = true, name = "f.cbz" }
    saver:watch("M", { ch(7, 1) })
    tick(seen)
    assert(saver:isSaved(7))
    os.remove(seen.saved["7"])
    assert(not saver:isSaved(7), "deleted file still counts as saved")
    teardown(seen)
end

function tests.unsafe_server_file_names_are_cleaned()
    local saver, seen = setup()
    seen.server.chapters[8] = { downloaded = true, name = "../What? A: B.cbz" }
    saver:watch("M", { ch(8, 1) })
    tick(seen)
    local path = seen.saved["8"]
    assert(path and path:sub(1, #seen.dir + 1) == seen.dir .. "/", tostring(path))
    assert(not path:sub(#seen.dir + 2):find("[/:?]"), path)
    teardown(seen)
end

-- ── Runner ──────────────────────────────────────────────────────────────────

local names = {}
for name in pairs(tests) do table.insert(names, name) end
table.sort(names)
local failed = 0
for _, name in ipairs(names) do
    local ok, err = pcall(tests[name])
    if ok then print("ok   " .. name)
    else failed = failed + 1; print("FAIL " .. name .. "\n    " .. tostring(err)) end
end
print(string.format("manga_saver_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
