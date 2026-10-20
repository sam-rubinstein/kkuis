-- 2-manga-cleanup.lua
-- Reading manga and freeing space, for chapters saved from Suwayomi (or
-- downloaded from an OPDS catalog). The server keeps every chapter, so
-- deleting here only frees space:
--
--   * Files each downloaded CBZ by series, from the ComicInfo.xml Suwayomi
--     writes into it: <download folder>/Manga/<Series>/<Series> 0058 - <title>.cbz.
--     A series' chapters then sit together, in reading order.
--   * At the end of a CBZ: "Delete & read next", "Read next", or "More…" for
--     KOReader's usual end-of-book choices. The next chapter is the next
--     number of the manga on the Suwayomi server, asked through the manga
--     plugin (package.loaded.kindle_ui_manga, see manga.koplugin/main.lua).
--     When the server has it, it's downloaded, filed and opened; when not,
--     the server is asked to download it and the plugin offers it once it's
--     on the Kindle. The chapter is marked finished either way.
--   * cleanupFinished(): deletes finished books and chapters in the download
--     folder after one confirmation. Used by the "Clean up" quick action in
--     2-sui-extra-actions.lua, reached through package.loaded.kindle_ui_cleanup.

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local userpatch = require("userpatch")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local DEFAULT_DIR = "/mnt/us/.books"

local M = {}

local function downloadDir()
    return ((G_reader_settings:readSetting("download_dir") or DEFAULT_DIR):gsub("/+$", ""))
end

local function isComic(path)
    local ext = util.getFileNameSuffix(path or ""):lower()
    return ext == "cbz" or ext == "cbr" or ext == "cb7"
end

local function deleteFile(file)
    -- Same as the file browser's delete: file, .sdr, history, collections.
    return require("apps/filemanager/filemanager"):deleteFile(file, true)
end

-- ── Filing downloaded chapters by series ────────────────────────────────────

-- Series, Number and Title from the archive's ComicInfo.xml, or nil.
local function comicInfo(path)
    local ok, Archiver = pcall(require, "ffi/archiver")
    if not ok then return nil end
    local reader = Archiver.Reader:new()
    if not reader:open(path) then return nil end
    local xml
    for entry in reader:iterate() do
        if entry.mode == "file" and entry.path:lower():match("comicinfo%.xml$") then
            xml = reader:extractToMemory(entry.path)
            break
        end
    end
    reader:close()
    if not xml then return nil end
    local function tag(name)
        local v = xml:match("<" .. name .. ">(.-)</" .. name .. ">")
        v = v and util.trim(util.htmlEntitiesToUtf8(v))
        if v and v ~= "" then return v end
    end
    return { series = tag("Series"), number = tag("Number"), title = tag("Title") }
end

-- "58" -> "0058", "58.5" -> "0058.5": file names sort in chapter order.
local function numberKey(number)
    local n = tonumber(number)
    if not n then return number end
    local whole = math.floor(n)
    local key = string.format("%04d", whole)
    if n > whole then key = key .. (string.format("%.4g", n - whole):match("%.%d+") or "") end
    return key
end

-- Move a downloaded comic into Manga/<Series>/. Returns its (new) path.
function M.fileComic(path)
    if not isComic(path) then return path end
    local info = comicInfo(path)
    if not (info and info.series) then return path end
    local dir = downloadDir() .. "/Manga/" .. util.getSafeFilename(info.series)
    util.makePath(dir)
    local parts = { info.series }
    if info.number then parts[#parts + 1] = numberKey(info.number) end
    local name = table.concat(parts, " ")
    if info.title then name = name .. " - " .. info.title end
    local target = dir .. "/" .. util.getSafeFilename(name .. "." .. util.getFileNameSuffix(path):lower(), dir)
    if target == path then return path end
    if lfs.attributes(target, "mode") == "file" then os.remove(target) end -- same chapter again
    local ok, err = os.rename(path, target)
    if not ok then
        logger.warn("manga patch: couldn't move", path, err)
        return path
    end
    return target
end

local function hookOPDS()
    local OPDSBrowser = package.loaded["opdsbrowser"]
    if not OPDSBrowser or OPDSBrowser._kindle_ui_filing then return end
    OPDSBrowser._kindle_ui_filing = true
    local orig = OPDSBrowser.downloadFile
    OPDSBrowser.downloadFile = function(self, local_path, remote_url, username, password, caller_callback)
        return orig(self, local_path, remote_url, username, password, function(path)
            local ok, filed = pcall(M.fileComic, path)
            if not ok then
                logger.warn("manga patch:", filed)
                filed = path
            end
            if caller_callback then caller_callback(filed) end
        end)
    end
end

userpatch.registerPatchPluginFunc("opds", function()
    -- Runs while plugins load: a failure here must not stop KOReader starting.
    local ok, err = pcall(hookOPDS)
    if not ok then logger.warn("manga patch:", err) end
end)

-- ── End of a chapter ────────────────────────────────────────────────────────

-- The next comic file in the same folder (names sort in chapter order).
local function nextLocalChapter(file)
    local dir = util.splitFilePathName(file):gsub("/+$", "")
    local files = {}
    for name in lfs.dir(dir) do
        local p = dir .. "/" .. name
        if name:sub(1, 1) ~= "." and isComic(p) and lfs.attributes(p, "mode") == "file" then
            files[#files + 1] = p
        end
    end
    table.sort(files)
    for i, p in ipairs(files) do
        if p == file then return files[i + 1] end
    end
end

-- The manga plugin's bridge to the Suwayomi server, or nil when the plugin
-- isn't loaded.
local function suwayomi() return package.loaded["kindle_ui_manga"] end

-- Download a chapter the server has next to `file` (tap the message to
-- cancel), file it by series and call done(path).
local function downloadChapter(chapter, file, done)
    local bridge = suwayomi()
    local dir = util.splitFilePathName(file):gsub("/+$", "")
    local part = dir .. "/.kui-next.cbz" -- hidden until filed
    local label = chapter.name or chapter.title or ""
    Trapper:wrap(function()
        local msg = InfoMessage:new{ text = T(_("Downloading “%1”…\n\nTap to cancel."), label) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local completed, res = Trapper:dismissableRunInSubprocess(function()
            local r = bridge.download(chapter.id, part)
            return { ok = r.ok, error = r.error }
        end, msg)
        if completed then
            msg.dismiss_callback = nil
            UIManager:close(msg)
        end
        if not (completed and res and res.ok) then
            os.remove(part)
            if completed then
                UIManager:show(InfoMessage:new{
                    text = T(_("Couldn't download the next chapter: %1"), res and res.error or "?"),
                })
            end
            return
        end
        local path = M.fileComic(part)
        if path == part then -- no ComicInfo.xml: name it after the chapter
            path = dir .. "/" .. util.getSafeFilename((chapter.title or "") .. " - " .. label .. ".cbz", dir)
            os.rename(part, path)
        end
        bridge.remember(chapter.id, path)
        done(path)
    end)
end

-- Open `next_file`; with `delete`, delete `file` once it's closed (its
-- settings are saved on close, after which the delete also removes them).
local function openNext(status, file, next_file, delete)
    UIManager:nextTick(function()
        require("apps/filemanager/filemanagerutil").openFile(status.ui, next_file)
        if delete then UIManager:scheduleIn(1, function() deleteFile(file) end) end
    end)
end

-- No next chapter anywhere: say so, and with `delete` close and delete.
local function lastChapter(status, file, delete, why)
    UIManager:show(InfoMessage:new{
        text = why or _("This is the latest chapter on Suwayomi. Following the series there downloads new ones when they come out."),
    })
    if delete then
        UIManager:nextTick(function()
            local dir = util.splitFilePathName(file)
            status.ui:onClose()
            deleteFile(file)
            require("apps/filemanager/filemanager"):showFiles(dir)
        end)
    end
end

local function readNext(status, delete)
    local file = status.document.file
    local info = comicInfo(file) or {}
    local number = tonumber(info.number)
    local local_next = nextLocalChapter(file)
    local local_number = local_next and tonumber((comicInfo(local_next) or {}).number)
    -- The file after this one here is the very next chapter: no need to ask.
    if local_next and (not (info.series and number) or (local_number and local_number <= number + 1)) then
        return openNext(status, file, local_next, delete)
    end
    if not (info.series and number) then
        return lastChapter(status, file, delete, _("This file has no series information, so the next chapter can't be looked up."))
    end
    local bridge = suwayomi()
    if not bridge then
        if local_next then return openNext(status, file, local_next, delete) end
        UIManager:show(InfoMessage:new{
            text = _("The Suwayomi plugin is off, so the next chapter can't be looked up."),
        })
        return
    end
    NetworkMgr:runWhenOnline(function()
        local chapter, err = bridge.findNext(file, info.series, number)
        if chapter == nil then
            if local_next then return openNext(status, file, local_next, delete) end
            UIManager:show(InfoMessage:new{ text = T(_("Suwayomi: %1"), err or "?") })
            return
        end
        if chapter == false or (local_number and tonumber(chapter.chapterNumber) >= local_number) then
            if local_next then return openNext(status, file, local_next, delete) end
            return lastChapter(status, file, delete)
        end
        if not chapter.isDownloaded then
            local res = bridge.queue(chapter)
            if not res.ok then
                UIManager:show(InfoMessage:new{ text = T(_("Suwayomi: %1"), res.error or "?") })
                return
            end
            return lastChapter(status, file, delete,
                T(_("“%1” is downloading on the server. You'll be asked to open it once it's on the Kindle."),
                    chapter.name or ""))
        end
        downloadChapter(chapter, file, function(path)
            openNext(status, file, path, delete)
        end)
    end)
end

local ReaderStatus = require("apps/reader/modules/readerstatus")
local orig_onEndOfBook = ReaderStatus.onEndOfBook

ReaderStatus.onEndOfBook = function(self)
    local file = self.document and self.document.file
    if not (file and isComic(file))
            or (G_reader_settings:readSetting("end_document_action") or "pop-up") ~= "pop-up" then
        return orig_onEndOfBook(self)
    end
    local top = UIManager:getTopmostVisibleWidget() or {}
    if top.name == "end_chapter" or top.name == "end_document" then return end
    self:markBook(true)
    local dialog
    dialog = ButtonDialog:new{
        name = "end_chapter",
        title = _("End of chapter"),
        title_align = "center",
        buttons = {
            {{
                text = _("Delete & read next"),
                callback = function()
                    UIManager:close(dialog)
                    readNext(self, true)
                end,
            }},
            {
                {
                    text = _("Read next"),
                    callback = function()
                        UIManager:close(dialog)
                        readNext(self, false)
                    end,
                },
                {
                    text = _("More…"),
                    callback = function()
                        UIManager:close(dialog)
                        orig_onEndOfBook(self)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

-- ── Clean up finished books and chapters ────────────────────────────────────

local function openDocument()
    local RUI = package.loaded["apps/reader/readerui"]
    local rui = RUI and RUI.instance
    return rui and rui.document and rui.document.file
end

local function finishedFiles()
    local DocumentRegistry = require("document/documentregistry")
    local BookList = require("ui/widget/booklist")
    local skip = openDocument()
    local files, bytes = {}, 0
    local function walk(dir)
        for name in lfs.dir(dir) do
            if name:sub(1, 1) ~= "." and not name:match("%.sdr$") then
                local p = dir .. "/" .. name
                local mode = lfs.attributes(p, "mode")
                if mode == "directory" then
                    walk(p)
                elseif mode == "file" and p ~= skip and DocumentRegistry:hasProvider(p)
                        and BookList.getBookStatus(p) == "complete" then
                    files[#files + 1] = p
                    bytes = bytes + (lfs.attributes(p, "size") or 0)
                end
            end
        end
    end
    local root = downloadDir()
    if lfs.attributes(root, "mode") == "directory" then walk(root) end
    table.sort(files)
    return files, bytes
end

-- Remove series folders left empty under Manga/.
local function removeEmptyDirs(dir)
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    for name in lfs.dir(dir) do
        local p = dir .. "/" .. name
        if name ~= "." and name ~= ".." and lfs.attributes(p, "mode") == "directory" then
            local empty = true
            for entry in lfs.dir(p) do
                if entry ~= "." and entry ~= ".." then empty = false break end
            end
            if empty then lfs.rmdir(p) end
        end
    end
end

function M.cleanupFinished()
    local files, bytes = finishedFiles()
    if #files == 0 then
        UIManager:show(InfoMessage:new{
            text = _("Nothing to clean up: no finished books or chapters in the download folder."),
            timeout = 4,
        })
        return
    end
    local names = {}
    for i = 1, math.min(#files, 6) do
        local _dir, name = util.splitFilePathName(files[i])
        names[#names + 1] = "• " .. name
    end
    if #files > 6 then names[#names + 1] = T(_("…and %1 more"), #files - 6) end
    UIManager:show(ConfirmBox:new{
        text = T(_("Delete %1 finished books and chapters (%2) from this Kindle?\n\n%3\n\n" ..
                "The servers keep their copies: get them again from Shelfmark or Suwayomi any time."),
            #files, util.getFriendlySize(bytes), table.concat(names, "\n")),
        ok_text = _("Delete"),
        ok_callback = function()
            local n = 0
            for _i, f in ipairs(files) do
                if deleteFile(f) then n = n + 1 end
            end
            removeEmptyDirs(downloadDir() .. "/Manga")
            local FM = package.loaded["apps/filemanager/filemanager"]
            local fm = FM and FM.instance
            if fm and fm.file_chooser then fm.file_chooser:refreshPath() end
            UIManager:show(InfoMessage:new{
                text = T(_("Deleted %1 files, freed %2."), n, util.getFriendlySize(bytes)),
                timeout = 3,
            })
        end,
    })
end

package.loaded["kindle_ui_cleanup"] = M
