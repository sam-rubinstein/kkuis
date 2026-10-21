-- kindle/patches/1-kui-unpack.lua: unpacks the installer's archive at
-- KOReader's start. Runs the real patch on temp folders, with KOReader's
-- modules stood in by tests/fakes/koreader_env.lua (tar for the archiver).

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local PATCH = here .. "/../kindle/patches/1-kui-unpack.lua"
local make_env = dofile(here .. "/fakes/koreader_env.lua")

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function sh(cmd) assert(os.execute(cmd) == true, "failed: " .. cmd) end
local function exists(path) return os.execute("test -e " .. quote(path)) == true end
local function slurp(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a"); f:close(); return s
end
local function write(path, text)
    sh("mkdir -p " .. quote(path:match("^(.*)/[^/]+$")))
    local f = assert(io.open(path, "wb")); f:write(text); f:close()
end

-- Temp folders made by kindle(); the runner removes them after each test.
local made = {}

-- A Kindle top folder with KOReader in it, and a folder to build archives in.
local function kindle()
    local work = io.popen("mktemp -d"):read("l")
    made[#made + 1] = work
    local top, build = work .. "/kindle", work .. "/build"
    sh("mkdir -p " .. quote(top .. "/koreader") .. " " .. quote(build))
    return { work = work, top = top, build = build,
             archive = top .. "/koreader/kindle_ui_update.archive" }
end

-- archive(k, files, deletes, extra_tar_args): tar the build folder's FILES
-- (path -> text, relative to the Kindle's top) into the update archive, the
-- delete list (if any) first.
local function archive(k, files, deletes, extra)
    local names = {}
    if deletes then
        write(k.build .. "/kindle_ui_delete.txt", table.concat(deletes, "\n") .. "\n")
        names[#names + 1] = "kindle_ui_delete.txt"
    end
    local sorted = {}
    for path in pairs(files) do sorted[#sorted + 1] = path end
    table.sort(sorted)
    for _, path in ipairs(sorted) do
        write(k.build .. "/" .. path, files[path])
        names[#names + 1] = path
    end
    for i, n in ipairs(names) do names[i] = quote(n) end
    sh("tar -cf " .. quote(k.archive) .. " -C " .. quote(k.build) .. " " .. (extra or "") .. " "
       .. table.concat(names, " "))
end

local function start_koreader(k)
    local env = make_env(k.top .. "/koreader")
    dofile(PATCH)
    return env
end

local tests = {}

function tests.unpacks_files_into_the_kindle_and_removes_the_archive()
    local k = kindle()
    write(k.top .. "/koreader/plugins/simpleui.koplugin/main.lua", "old")
    archive(k, {
        ["koreader/plugins/simpleui.koplugin/main.lua"] = "new",
        ["koreader/plugins/bookshelf.koplugin/screens/a.lua"] = "a",
        [".screensavers/f-01.png"] = "png",
        ["emergency.sh"] = "#!/bin/sh",
    })
    start_koreader(k)
    assert(slurp(k.top .. "/koreader/plugins/simpleui.koplugin/main.lua") == "new", "main.lua not replaced")
    assert(slurp(k.top .. "/koreader/plugins/bookshelf.koplugin/screens/a.lua") == "a", "new folder not made")
    assert(slurp(k.top .. "/.screensavers/f-01.png") == "png", "top-folder file not unpacked")
    assert(slurp(k.top .. "/emergency.sh") == "#!/bin/sh")
    assert(not exists(k.archive), "archive left behind")
end

function tests.deletes_what_the_list_names_before_unpacking()
    local k = kindle()
    write(k.top .. "/koreader/plugins/rakuyomi.koplugin/sub/main.lua", "retired")
    write(k.top .. "/koreader/cache/fontlist/fontinfo.dat", "cache")
    write(k.top .. "/koreader/settings/history.lua", "keep")
    archive(k, { ["koreader/patches/2-a.lua"] = "patch" },
            { "koreader/plugins/rakuyomi.koplugin", "koreader/cache/fontlist" })
    start_koreader(k)
    assert(not exists(k.top .. "/koreader/plugins/rakuyomi.koplugin"), "retired plugin kept")
    assert(not exists(k.top .. "/koreader/cache/fontlist"), "font cache kept")
    assert(slurp(k.top .. "/koreader/settings/history.lua") == "keep", "unlisted file deleted")
    assert(slurp(k.top .. "/koreader/patches/2-a.lua") == "patch")
end

function tests.never_deletes_outside_the_kindle()
    local k = kindle()
    write(k.work .. "/outside.txt", "safe")
    archive(k, { ["koreader/x.lua"] = "x" }, { "../outside.txt", "/" .. k.work .. "/outside.txt" })
    start_koreader(k)
    assert(slurp(k.work .. "/outside.txt") == "safe", "deleted outside the Kindle")
end

function tests.creates_empty_folders_listed_in_the_archive()
    local k = kindle()
    sh("mkdir -p " .. quote(k.build .. "/.books"))
    archive(k, { ["koreader/x.lua"] = "x" }, nil, "--no-recursion .books")
    start_koreader(k)
    assert(os.execute("test -d " .. quote(k.top .. "/.books")) == true, ".books not created")
end

function tests.keeps_the_archive_when_it_cannot_be_read()
    local k = kindle()
    write(k.archive, "not an archive")
    local env = start_koreader(k)
    assert(exists(k.archive), "unreadable archive deleted")
    assert(table.concat(env.log, "\n"):find("couldn't unpack", 1, true), "failure not logged")
end

function tests.does_nothing_without_an_archive()
    local k = kindle()
    local env = start_koreader(k)
    assert(#env.log == 0, "logged: " .. table.concat(env.log, "; "))
end

local names = {}
for name in pairs(tests) do names[#names + 1] = name end
table.sort(names)
local failed = 0
for _, name in ipairs(names) do
    local ok, err = pcall(tests[name])
    for i = #made, 1, -1 do
        os.execute("rm -rf " .. quote(made[i]))
        made[i] = nil
    end
    if ok then print("ok   " .. name)
    else failed = failed + 1; print("FAIL " .. name .. "\n    " .. tostring(err)) end
end
print(string.format("unpack_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
