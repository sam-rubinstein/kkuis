--[[--
Saves chapters to this device once the Suwayomi server has downloaded them.

watch() takes the chapters just queued (or already on the server). Every
POLL_SECONDS the saver asks the server which of them are ready, fetches the
ready ones one at a time as CBZ files, and when a batch is done offers to
open its first chapter. A chapter is dropped when the server's download of
it fails, when three tries to fetch it fail, or after WATCH_LIMIT_SECONDS
without any chapter of its batch arriving.

Everything that touches KOReader comes in through `deps` (see Saver.new), so
this file runs in plain Lua for the tests.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local POLL_SECONDS = 10
local WATCH_LIMIT_SECONDS = 2 * 60 * 60
local MAX_TRIES = 3

local Q_STATUS = [[query($ids: [Int!]!) {
  chapters(filter: { id: { in: $ids } }) { nodes { id isDownloaded } }
  downloadStatus { queue { state chapter { id } } } }]]

local Saver = {}
Saver.__index = Saver

--[[
deps:
  api()                fresh Suwayomi client (suwayomi_api.lua)
  dir()                folder to save into; must exist
  file(path)           optional: files a saved chapter, returns its new path
  saved                table chapter id (string) -> path; kept by the caller
  save_settings()      persists `saved`
  schedule(secs, fn)   run fn later (UIManager:scheduleIn)
  run(task, done)      run task() in the background, then done(result)
  notify(text)         short message
  offer(title, paths, failed)  a batch is done and paths (reading order) were saved
  now()                seconds (os.time)
]]
function Saver.new(deps)
    return setmetatable({ deps = deps, watching = {}, saving = false, poll_pending = false }, Saver)
end

local function fileExists(path)
    local fh = path and io.open(path, "rb")
    if fh then fh:close() return true end
    return false
end

-- The saved copy of a chapter, or nil when it isn't on this device (any more).
function Saver:isSaved(chapter_id)
    local path = self.deps.saved[tostring(chapter_id)]
    if fileExists(path) then return path end
end

-- Characters FAT (the Kindle's storage) refuses, and leading dots
-- (hidden files, "..").
local function safeName(name)
    name = name:gsub('[%c/\\:*?"<>|]', "_"):gsub("^[%s%.]+", "")
    if name == "" then name = "chapter.cbz" end
    return name
end

-- Save `chapters` ({ id, name, chapterNumber }, reading order) of the manga
-- called `title` as soon as the server has them.
function Saver:watch(title, chapters)
    local batch = { title = title, pending = 0, saved = {}, failed = 0, last_progress = self.deps.now() }
    for i, c in ipairs(chapters) do
        local id = tostring(c.id)
        if not self.watching[id] then
            self.watching[id] = { id = id, batch = batch, order = i, chapter = c, tries = 0 }
            batch.pending = batch.pending + 1
        end
    end
    if batch.pending > 0 then self:later(1) end
end

function Saver:later(seconds)
    if self.poll_pending then return end
    self.poll_pending = true
    self.deps.schedule(seconds or POLL_SECONDS, function()
        self.poll_pending = false
        self:poll()
    end)
end

function Saver:finish(batch)
    if batch.pending > 0 then return end
    if #batch.saved > 0 then
        table.sort(batch.saved, function(a, b) return a.order < b.order end)
        local paths = {}
        for i, s in ipairs(batch.saved) do paths[i] = s.path end
        self.deps.offer(batch.title, paths, batch.failed)
    else
        self.deps.notify(T(_("Couldn't save “%1” to this device."), batch.title or ""))
    end
end

function Saver:drop(w)
    if not self.watching[w.id] then return end
    self.watching[w.id] = nil
    w.batch.failed = w.batch.failed + 1
    w.batch.pending = w.batch.pending - 1
    self:finish(w.batch)
end

function Saver:stopAll(message)
    self.watching = {}
    self.deps.notify(message)
end

function Saver:poll()
    if self.saving or next(self.watching) == nil then return end
    local ids = {}
    for id in pairs(self.watching) do ids[#ids + 1] = tonumber(id) end
    local res = self.deps.api():gql(Q_STATUS, { ids = ids }, 15)
    if not res.ok then
        if res.need_login then
            return self:stopAll(_("Suwayomi: log in again to save chapters"))
        end
        return self:later()
    end
    local ready, failed = {}, {}
    local data = res.data or {}
    for _i, node in ipairs(data.chapters and data.chapters.nodes or {}) do
        if node.isDownloaded then ready[tostring(node.id)] = true end
    end
    local queue = data.downloadStatus and data.downloadStatus.queue or {}
    for _i, d in ipairs(queue) do
        if d.state == "ERROR" and d.chapter then failed[tostring(d.chapter.id)] = true end
    end

    local now, next_one = self.deps.now(), nil
    local list = {}
    for _id, w in pairs(self.watching) do list[#list + 1] = w end
    table.sort(list, function(a, b)
        if a.batch.last_progress ~= b.batch.last_progress then
            return a.batch.last_progress < b.batch.last_progress
        end
        return a.order < b.order
    end)
    for _i, w in ipairs(list) do
        if ready[w.id] then
            next_one = next_one or w
        elseif failed[w.id] or now - w.batch.last_progress > WATCH_LIMIT_SECONDS then
            self:drop(w)
        end
    end
    if next_one then return self:save(next_one) end
    if next(self.watching) ~= nil then self:later() end
end

function Saver:save(w)
    local deps = self.deps
    local dir = deps.dir()
    local tmp = dir .. "/.manga-" .. w.id .. ".part"
    local api = deps.api()
    self.saving = true
    w.tries = w.tries + 1
    deps.run(function() return api:downloadChapter(w.id, tmp) end, function(res)
        self.saving = false
        if not self.watching[w.id] then os.remove(tmp) return end -- stopped meanwhile
        if not (res and res.ok) then
            os.remove(tmp)
            if res and res.need_login then
                return self:stopAll(_("Suwayomi: log in again to save chapters"))
            end
            if w.tries >= MAX_TRIES then self:drop(w) end
            if next(self.watching) ~= nil then self:later() end
            return
        end
        local fallback = (w.batch.title or "Manga") .. " - " .. (w.chapter.name or w.id) .. ".cbz"
        local path = dir .. "/" .. safeName(res.name or fallback)
        local ok, err = os.rename(tmp, path)
        if not ok then
            os.remove(tmp)
            deps.notify(T(_("Couldn't save “%1”: %2"), w.chapter.name or "", tostring(err)))
            return self:drop(w)
        end
        if deps.file then path = deps.file(path) or path end
        deps.saved[w.id] = path
        deps.save_settings()
        self.watching[w.id] = nil
        local batch = w.batch
        batch.saved[#batch.saved + 1] = { order = w.order, path = path }
        batch.last_progress = deps.now()
        batch.pending = batch.pending - 1
        self:finish(batch)
        self:poll()
    end)
end

return Saver
