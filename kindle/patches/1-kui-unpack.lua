-- 1-kui-unpack.lua
-- Kindles that connect over MTP (the 2024 models, the Scribe) don't take
-- the installer's ~1,300 separate files reliably, so over MTP the installer
-- sends one archive, koreader/kindle_ui_update.archive, and this patch
-- unpacks it the next time KOReader starts. Patches starting with 1- run
-- before KOReader reads its settings, fonts, plugins or later patches
-- (reader.lua), so everything unpacked is used on this very start.
--
-- Paths in the archive are relative to the Kindle's top folder (/mnt/us).
-- An optional entry kindle_ui_delete.txt, placed first, lists paths (one
-- per line) to delete before anything is unpacked: retired plugins and
-- KOReader's font cache. The archive is deleted once all of it is unpacked;
-- if anything fails it stays, and the next start tries again (unpacking
-- twice gives the same result).
--
-- On a Kindle connected as a drive the installer copies files directly and
-- there is no archive, so this does nothing.

local ARCHIVE = "kindle_ui_update.archive"
local DELETE_LIST = "kindle_ui_delete.txt"

local logger = require("logger")

-- PATH if it's relative and stays inside the folder it's relative to.
local function safe(path)
    if path == "" or path:sub(1, 1) == "/" then return nil end
    for part in path:gmatch("[^/]+") do
        if part == ".." then return nil end
    end
    return path
end

local function unpack(lfs, archive_path, root)
    local function remove_tree(path)
        if lfs.attributes(path, "mode") == "directory" then
            for name in lfs.dir(path) do
                if name ~= "." and name ~= ".." then remove_tree(path .. "/" .. name) end
            end
            lfs.rmdir(path)
        else
            os.remove(path)
        end
    end
    local function make_dirs(path)
        local at = ""
        for part in path:gmatch("[^/]+") do
            at = at .. "/" .. part
            if lfs.attributes(at, "mode") ~= "directory" then lfs.mkdir(at) end
        end
    end

    local Archiver = require("ffi/archiver")
    local reader = Archiver.Reader:new()
    if not reader:open(archive_path) then return false, reader.err or "can't open it" end
    local count, failed = 0, nil
    for entry in reader:iterate() do
        local rel = safe((entry.path:gsub("^%./", ""):gsub("/+$", "")))
        if not rel then
            failed = "unsafe path " .. entry.path
            break
        end
        local dest = root .. "/" .. rel
        if rel == DELETE_LIST then
            for line in (reader:extractToMemory(entry.path) or ""):gmatch("[^\r\n]+") do
                local target = safe(line)
                if target and lfs.attributes(root .. "/" .. target, "mode") then
                    remove_tree(root .. "/" .. target)
                end
            end
        elseif entry.mode == "directory" then
            make_dirs(dest)
        elseif entry.mode == "file" then
            make_dirs(dest:match("^(.*)/[^/]+$"))
            os.remove(dest)   -- replace the old file rather than write into it
            if not reader:extractToPath(entry.path, dest) then
                failed = (reader.err or "couldn't write it") .. ": " .. rel
                break
            end
            count = count + 1
        end
    end
    reader:close()
    if failed then return false, failed end
    return true, count
end

-- Anything going wrong here must not stop KOReader from starting.
local ok, err = pcall(function()
    local lfs = require("libs/libkoreader-lfs")
    local data = require("datastorage"):getFullDataDir()   -- /mnt/us/koreader
    local archive = data .. "/" .. ARCHIVE
    if lfs.attributes(archive, "mode") ~= "file" then return end
    local root = data:match("^(.*)/[^/]+$")
    local done, result = unpack(lfs, archive, root)
    if done then
        os.remove(archive)
        logger.info("kindle_ui: unpacked", result, "files from the installer")
    else
        logger.warn("kindle_ui: couldn't unpack the installer's update, trying again next start:", result)
    end
end)
if not ok then logger.warn("kindle_ui unpack patch:", err) end
