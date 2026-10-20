-- kindle/plugins/manga.koplugin/manga_next.lua: finding the chapter after
-- the one just read on the Suwayomi server, against a fake server.

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
package.path = here .. "/../kindle/plugins/manga.koplugin/?.lua;" .. package.path

package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/util"] = {
    template = function(s, ...)
        local args = { ... }
        return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
    end,
}

local Next = require("manga_next")

-- A fake server: mangas[id] = { title, inLibrary, chapters = { ... } };
-- chapter_manga[chapter id] = manga id. Records the queries it answers.
local function fakeServer(mangas)
    local server = { mangas = mangas, calls = {} }
    function server:gql(query, vars)
        self.calls[#self.calls + 1] = query
        if self.down then return { ok = false, error = "HTTP 502" } end
        if query:find("chapter(id:", 1, true) then
            for mid, m in pairs(self.mangas) do
                for _i, c in ipairs(m.chapters) do
                    if c.id == vars.id then return { ok = true, data = { chapter = { id = c.id, mangaId = mid } } } end
                end
            end
            return { ok = true, data = { chapter = nil } }
        elseif query:find("mangas(filter:", 1, true) then
            local nodes = {}
            for mid, m in pairs(self.mangas) do
                if m.title:lower() == vars.title:lower() then
                    nodes[#nodes + 1] = { id = mid, title = m.title, inLibrary = m.inLibrary or false }
                end
            end
            table.sort(nodes, function(a, b) return a.id < b.id end)
            return { ok = true, data = { mangas = { nodes = nodes } } }
        elseif query:find("manga(id:", 1, true) then
            local m = self.mangas[vars.id]
            return { ok = true, data = { manga = m and { id = vars.id, title = m.title,
                chapters = { nodes = m.chapters } } } }
        end
        error("unexpected query " .. query)
    end
    return server
end

local function ch(id, number, downloaded, order)
    return { id = id, name = "Ch. " .. number, chapterNumber = number, isDownloaded = downloaded or false,
        sourceOrder = order or id }
end

-- ── Tests ───────────────────────────────────────────────────────────────────

local tests = {}

function tests.next_chapter_of_a_saved_chapter_comes_from_its_own_manga()
    local server = fakeServer{
        [1] = { title = "Medalist", inLibrary = true, chapters = { ch(132, 53, true), ch(133, 54, false) } },
        [9] = { title = "Medalist", chapters = { ch(900, 53), ch(901, 54, true) } },
    }
    local saved = { ["132"] = "/mnt/us/.books/Manga/Medalist/Medalist 0053.cbz" }
    local next_one, err = Next.find(server, saved, "/mnt/us/.books/Manga/Medalist/Medalist 0053.cbz", "Medalist", 53)
    assert(next_one, tostring(err))
    assert(next_one.id == 133, "id " .. tostring(next_one.id))
    assert(next_one.title == "Medalist")
    assert(next_one.isDownloaded == false)
end

function tests.chapter_from_elsewhere_is_found_by_series_title_preferring_followed()
    local server = fakeServer{
        [3] = { title = "Medalist", chapters = { ch(30, 53), ch(31, 54) } },
        [4] = { title = "medalist", inLibrary = true, chapters = { ch(40, 53), ch(41, 54, true) } },
    }
    local next_one = Next.find(server, {}, "/x/old.cbz", "Medalist", 53)
    assert(next_one and next_one.id == 41, "picked " .. tostring(next_one and next_one.id))
end

function tests.skips_ahead_to_the_lowest_higher_number_and_prefers_a_downloaded_copy()
    local server = fakeServer{
        [1] = { title = "M", inLibrary = true, chapters = {
            ch(1, 3), ch(2, 3.5, false, 1), ch(3, 3.5, true, 2), ch(4, 4), ch(5, 3.1) } },
    }
    local next_one = Next.find(server, {}, "/x.cbz", "M", 3)
    assert(next_one and next_one.id == 5, "after 3: " .. tostring(next_one and next_one.id))
    next_one = Next.find(server, {}, "/x.cbz", "M", 3.1)
    assert(next_one and next_one.id == 3, "after 3.1: " .. tostring(next_one and next_one.id))
end

function tests.latest_chapter_has_no_next()
    local server = fakeServer{ [1] = { title = "M", inLibrary = true, chapters = { ch(1, 1), ch(2, 2) } } }
    local next_one, err = Next.find(server, {}, "/x.cbz", "M", 2)
    assert(next_one == false and err == nil, "expected false, got " .. tostring(next_one))
end

function tests.unknown_series_says_so()
    local server = fakeServer{ [1] = { title = "Other", chapters = { ch(1, 1) } } }
    local next_one, err = Next.find(server, {}, "/x.cbz", "Medalist", 1)
    assert(next_one == nil and err and err:find("Medalist", 1, true), tostring(err))
end

function tests.server_problem_is_passed_on()
    local server = fakeServer{}
    server.down = true
    local next_one, err = Next.find(server, {}, "/x.cbz", "M", 1)
    assert(next_one == nil and err and err:find("502", 1, true), tostring(err))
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
print(string.format("manga_next_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
