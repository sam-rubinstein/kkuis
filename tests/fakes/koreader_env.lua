-- Stand-ins for the KOReader modules kindle/patches/1-kui-unpack.lua uses,
-- over real folders, so the patch can run in the tests with plain Lua:
--   libs/libkoreader-lfs  through shell commands (test, ls, mkdir, rmdir)
--   ffi/archiver          a Reader through tar -tf / tar -xOf; KUI_TAR=bsdtar
--                         uses libarchive's own tool, which reads zips too
--   datastorage           KOReader's folder is the given DATA_DIR
--   logger                lines kept in env.log
-- Usage: local env = dofile("tests/fakes/koreader_env.lua")(DATA_DIR)

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local TAR = os.getenv("KUI_TAR") or "tar"
local function run(cmd) return os.execute(cmd) == true end
local function read(cmd)
    local p = io.popen(cmd)
    local out = p:read("a")
    local ok = p:close()
    return ok and out or nil
end

local lfs = {}
function lfs.attributes(path, what)
    local mode = run("test -d " .. quote(path)) and "directory"
        or run("test -f " .. quote(path)) and "file" or nil
    if not mode then return nil end
    if what == "mode" then return mode end
    return { mode = mode }
end
function lfs.dir(path)
    local names = { ".", ".." }
    for name in (read("ls -A " .. quote(path)) or ""):gmatch("[^\n]+") do names[#names + 1] = name end
    local i = 0
    return function() i = i + 1; return names[i] end
end
function lfs.mkdir(path) return run("mkdir " .. quote(path) .. " 2>/dev/null") end
function lfs.rmdir(path) return run("rmdir " .. quote(path) .. " 2>/dev/null") end
function lfs.currentdir() return (read("pwd"):gsub("\n$", "")) end

local Reader = {}
Reader.__index = Reader
function Reader:new() return setmetatable({ entries = {} }, self) end
function Reader:open(path)
    local list = read(TAR .. " -tf " .. quote(path) .. " 2>/dev/null")
    if not list then self.err = "can't open " .. path; return end
    self.path = path
    for name in list:gmatch("[^\n]+") do
        local dir = name:sub(-1) == "/"
        self.entries[#self.entries + 1] = { path = name, mode = dir and "directory" or "file" }
    end
    return true
end
function Reader:iterate()
    local i = 0
    return function() i = i + 1; return self.entries[i] end
end
function Reader:extractToMemory(key) return read(TAR .. " -xOf " .. quote(self.path) .. " " .. quote(key)) end
function Reader:extractToPath(key, dest)
    return run(TAR .. " -xOf " .. quote(self.path) .. " " .. quote(key) .. " > " .. quote(dest))
end
function Reader.close() end

return function(data_dir)
    local env = { log = {} }
    package.loaded["libs/libkoreader-lfs"] = lfs
    package.loaded["ffi/archiver"] = { Reader = Reader }
    package.loaded["datastorage"] = {
        getDataDir = function() return data_dir end,
        getFullDataDir = function() return data_dir end,
    }
    local function log(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
        env.log[#env.log + 1] = table.concat(parts, " ")
    end
    package.loaded["logger"] = { info = log, warn = log, dbg = log }
    return env
end
