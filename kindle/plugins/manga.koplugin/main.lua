--[[--
Suwayomi for KOReader (manga.koplugin).

Search the manga sources of a Suwayomi-Server and have the *server* download
chapters, the way shelfmark.koplugin does for books. Once the server has a
chapter, it is saved to this device as a CBZ (manga_saver.lua) and filed by
series when the kindle_ui manga patch is installed; when a batch is done the
plugin offers to open its first chapter. "Save chapters to this device" in
the menu turns that off.

Sources are the server's installed English sources. Talking to the manga
sites (and solving Cloudflare) happens on the server, so searches and
chapter lists can take a while; they run in a separate process behind a
message that cancels them when tapped.
]]

local ConfirmBox = require("ui/widget/confirmbox")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local MultiConfirmBox = require("ui/widget/multiconfirmbox")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local TextViewer = require("ui/widget/textviewer")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local Api = require("suwayomi_api")
local Saver = require("manga_saver")
local Next = require("manga_next")

local SETTINGS_KEY = "manga"
local LANGS = { en = true }       -- source languages offered
-- Sources listed (and searched) first, in this order; the rest follow A-Z.
local ORDER = { "MangaFire", "Kagane", "Weeb Central", "BatCave", "MangaDex" }
local SEARCH_TIMEOUT = 60         -- per source; the server may be solving Cloudflare
local CHAPTER_TIMEOUT = 120
local LATEST_CHOICES = { 1, 3, 5, 10, 25, 50 }

-- ── GraphQL ─────────────────────────────────────────────────────────────────

local Q_SOURCES = "{ sources { nodes { id name displayName lang } } }"

local Q_SEARCH = [[mutation($s: LongString!, $q: String) {
  fetchSourceManga(input: { source: $s, type: SEARCH, page: 1, query: $q }) {
    mangas { id title inLibrary } } }]]

local Q_MANGA = [[mutation($id: Int!) {
  fetchManga(input: { id: $id }) {
    manga { id title author artist status description genre inLibrary } }
  fetchChapters(input: { mangaId: $id }) {
    chapters { id name chapterNumber sourceOrder isDownloaded } } }]]

-- Queuing starts the server's downloader by itself.
local Q_ENQUEUE = [[mutation($ids: [Int!]!) {
  enqueueChapterDownloads(input: { ids: $ids }) { downloadStatus { state } } }]]

-- Waits for the downloader to change state (the server gives up after 30 s).
local Q_START = "mutation { startDownloader(input: {}) { downloadStatus { state } } }"

local Q_FOLLOW = [[mutation($id: Int!, $on: Boolean!) {
  updateManga(input: { id: $id, patch: { inLibrary: $on } }) { manga { id inLibrary } } }]]

local Q_DOWNLOADS = [[{ downloadStatus { state
  queue { progress state manga { title } chapter { name } } } }]]

local Q_FOLLOWING = [[{ mangas(condition: { inLibrary: true }) {
  nodes { id title downloadCount source { id name displayName } } } }]]

-- ── State and settings ──────────────────────────────────────────────────────

-- Shared by the file manager's and the reader's plugin instances.
local Shared = {
    sources = nil,  -- the server's sources in LANGS, see loadSources()
    saver = nil,    -- saves finished chapters to this device, see saver()
    instance = nil, -- the plugin instance that started last (owns the menu)
}

local Manga = WidgetContainer:extend{
    name = "manga",
    is_doc_only = false,
}

local function settings()
    local s = G_reader_settings:readSetting(SETTINGS_KEY)
    if type(s) ~= "table" then
        s = {}
        G_reader_settings:saveSetting(SETTINGS_KEY, s)
    end
    s.source_off = s.source_off or {}
    s.saved = s.saved or {} -- chapter id -> path on this device
    if s.auto_save == nil then s.auto_save = true end
    return s
end

local function saveSettings()
    G_reader_settings:saveSetting(SETTINGS_KEY, settings())
end

local function sourceName(src)
    return src and (src.name or src.displayName) or _("Unknown source")
end

local function sourceRank(src)
    for i, name in ipairs(ORDER) do
        if src.name == name then return i end
    end
    return #ORDER + 1
end

local function chapterLabel(c)
    if c.name and c.name ~= "" then return c.name end
    return T(_("Chapter %1"), c.chapterNumber or "?")
end

-- Oldest first.
local function sortChapters(chapters)
    table.sort(chapters, function(a, b)
        local na, nb = tonumber(a.chapterNumber) or -1, tonumber(b.chapterNumber) or -1
        if na ~= nb then return na < nb end
        return (tonumber(a.sourceOrder) or 0) < (tonumber(b.sourceOrder) or 0)
    end)
end

local function shorten(text, max)
    text = tostring(text or "")
    if #text <= max then return text end
    return text:sub(1, max - 1) .. "…"
end

-- ── Plugin setup ────────────────────────────────────────────────────────────

function Manga:init()
    Shared.instance = self
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function Manga:onDispatcherRegisterActions()
    Dispatcher:registerAction("manga_search", {
        category = "none",
        event = "MangaSearch",
        title = _("Suwayomi: search manga"),
        general = true,
    })
    Dispatcher:registerAction("manga_downloads", {
        category = "none",
        event = "MangaDownloads",
        title = _("Suwayomi: downloads on the server"),
        general = true,
    })
end

function Manga:onMangaSearch()
    self:open(function() self:showSearchDialog() end)
    return true
end

function Manga:onMangaDownloads()
    self:open(function() self:showDownloads() end)
    return true
end

function Manga:api()
    local s = settings()
    return Api.new{
        base_url = s.server_url,
        cafile = Api.pickCafile((self.path or ".") .. "/roots.pem"),
        username = s.username,
        password = s.password,
    }
end

-- ── Small UI helpers ────────────────────────────────────────────────────────

-- Run `fn` while a message is on screen. For calls that take a moment.
local function busy(text, fn)
    local msg = InfoMessage:new{ text = text }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local ok, res = pcall(fn)
    UIManager:close(msg)
    if not ok then
        logger.err("Suwayomi:", res)
        return { ok = false, error = tostring(res) }
    end
    return res
end

-- Run `task` in a separate process (inside Trapper:wrap) while a centered
-- message shows; tapping the message cancels it.
local function runInBackground(text, task)
    local msg = InfoMessage:new{ text = text }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local completed, res = Trapper:dismissableRunInSubprocess(task, msg)
    if completed then
        msg.dismiss_callback = nil
        UIManager:close(msg)
    end
    return completed, res
end

-- Short centered message that closes by itself.
local function notify(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 3 })
end

function Manga:showError(res, retry)
    if res and res.need_login then
        self:editAccount(retry, _("The server didn't accept the login"))
        return
    end
    UIManager:show(InfoMessage:new{
        text = T(_("Suwayomi: %1"), res and res.error or _("unknown error")),
    })
end

-- ── Saving chapters to this device ──────────────────────────────────────────

-- KOReader's download folder (the OPDS one), where the manga patch files
-- chapters by series.
local function downloadDir()
    local dir = G_reader_settings:readSetting("download_dir")
        or require("apps/filemanager/filemanagerutil").getHomeFolder()
        or lfs.currentdir()
    dir = dir:gsub("/+$", "")
    if lfs.attributes(dir, "mode") ~= "directory" then util.makePath(dir) end
    return dir
end

-- Run `task` in a subprocess so a long download doesn't freeze the screen;
-- `done(result)` runs here once it ends. `result` must be JSON-friendly.
local function runInSubprocess(task, done)
    local ffiutil = require("ffi/util")
    local rapidjson = require("rapidjson")
    local pid, read_fd = ffiutil.runInSubProcess(function(_pid, write_fd)
        local ok, res = pcall(task)
        if not ok then res = { ok = false, error = tostring(res) } end
        ffiutil.writeToFD(write_fd, rapidjson.encode(res), true)
    end, true)
    if not pid then
        done({ ok = false, error = tostring(read_fd) })
        return
    end
    local function check()
        if not ffiutil.isSubProcessDone(pid) then
            UIManager:scheduleIn(1, check)
            return
        end
        done(Api.decode(ffiutil.readAllFromFD(read_fd)) or { ok = false, error = "no answer" })
    end
    UIManager:scheduleIn(1, check)
end

-- Move a saved chapter into Manga/<Series>/ when the manga patch
-- (kindle/patches/2-manga-cleanup.lua) is installed.
local function fileChapter(path)
    local patch = package.loaded["kindle_ui_cleanup"]
    if patch and patch.fileComic then
        local ok, filed = pcall(patch.fileComic, path)
        if ok and filed then path = filed else logger.warn("Suwayomi: filing failed:", filed) end
    end
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance then FileManager.instance:onRefresh() end
    return path
end

local function openChapter(path)
    if Shared.instance then Shared.instance:closeMenu() end
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI.instance then
        ReaderUI.instance:switchDocument(path)
    else
        ReaderUI:showReader(path)
    end
end

local function offerOpen(title, paths, failed)
    local text = #paths == 1
        and T(_("Saved a chapter of “%1” to this device."), title or "")
        or T(_("Saved %1 chapters of “%2” to this device."), #paths, title or "")
    if failed > 0 then
        text = text .. "\n" .. T(_("%1 couldn't be saved."), failed)
    end
    UIManager:show(ConfirmBox:new{
        text = text .. "\n\n" .. (#paths == 1 and _("Open it now?") or _("Open the first one now?")),
        ok_text = _("Open"),
        cancel_text = _("Later"),
        ok_callback = function() openChapter(paths[1]) end,
    })
end

-- One saver for the file manager's and the reader's plugin instances.
local function saver()
    if not Shared.saver then
        Shared.saver = Saver.new{
            api = function() return Shared.instance:api() end,
            dir = downloadDir,
            file = fileChapter,
            saved = settings().saved,
            save_settings = saveSettings,
            schedule = function(seconds, fn) UIManager:scheduleIn(seconds, fn) end,
            run = runInSubprocess,
            notify = notify,
            offer = offerOpen,
            now = os.time,
        }
    end
    return Shared.saver
end

-- What "Read next" in kindle/patches/2-manga-cleanup.lua uses to get the
-- next chapter from the server (package.loaded.kindle_ui_manga).
local Bridge = {}

-- See manga_next.lua: the chapter after `number`, false, or nil, error.
function Bridge.findNext(file, series, number)
    if not Shared.instance then return nil, _("Suwayomi isn't ready yet.") end
    return Next.find(Shared.instance:api(), settings().saved, file, series, number)
end

-- Fetch a chapter the server has to `path`. Blocks: run it in a subprocess.
function Bridge.download(chapter_id, path)
    return Shared.instance:api():downloadChapter(chapter_id, path)
end

-- Count a fetched chapter as on this device.
function Bridge.remember(chapter_id, path)
    settings().saved[tostring(chapter_id)] = path
    saveSettings()
end

-- Queue a chapter on the server; it's saved here (and offered) when ready.
function Bridge.queue(chapter)
    local res = Shared.instance:api():gql(Q_ENQUEUE, { ids = { chapter.id } })
    if res.ok then saver():watch(chapter.title, { chapter }) end
    return res
end

package.loaded["kindle_ui_manga"] = Bridge

-- ── Menu window with back navigation (as in shelfmark.koplugin) ─────────────

function Manga:ensureMenu()
    if self.menu then return end
    self.stack = {}
    self.menu = Menu:new{
        title = _("Suwayomi"),
        subtitle = "",
        item_table = {},
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        title_bar_left_icon = "home",
        onLeftButtonTap = function() self:showHome() end,
        onReturn = function() self:goBack() end,
        onClose = function() self:closeMenu() return true end,
        onCloseAllMenus = function() self:closeMenu() return true end,
    }
    self.menu.paths = self.stack -- enables the return arrow when not empty
    UIManager:show(self.menu)
end

function Manga:closeMenu()
    if self.menu then
        UIManager:close(self.menu)
        self.menu = nil
    end
    self.stack = {}
    self.current = nil
end

local function firstItemOnPage(menu)
    return ((menu.page or 1) - 1) * (menu.perpage or 1) + 1
end

-- Show a new list, remembering the current one for the return arrow.
function Manga:push(title, items, subtitle)
    self:ensureMenu()
    if self.current then
        self.current.itemnumber = firstItemOnPage(self.menu)
        table.insert(self.stack, self.current)
    end
    self.current = { title = title, items = items, subtitle = subtitle or "" }
    self.menu:switchItemTable(title, items, nil, nil, subtitle or "")
end

-- Replace the items of the current list (keeps the page when possible).
function Manga:replace(items, itemnumber, subtitle)
    if not (self.menu and self.current) then return end
    self.current.items = items
    if subtitle then self.current.subtitle = subtitle end
    self.menu:switchItemTable(nil, items, itemnumber or firstItemOnPage(self.menu), nil, subtitle)
end

-- A list can set `on_leave` (run after going back from it).
function Manga:goBack()
    local prev = table.remove(self.stack)
    if not prev then
        self:closeMenu()
        return
    end
    local leaving = self.current
    self.current = prev
    self.menu:switchItemTable(prev.title, prev.items, prev.itemnumber, nil, prev.subtitle or "")
    if leaving and leaving.on_leave then leaving.on_leave() end
end

-- ── Opening, sources ────────────────────────────────────────────────────────

function Manga:open(then_do)
    if not self:api():isConfigured() then
        self:editAccount(function() self:open(then_do) end)
        return
    end
    NetworkMgr:runWhenOnline(function()
        if not self:loadSources() then return end
        self:showHome()
        if then_do then then_do() end
    end)
end

-- The server's sources in LANGS, ORDER first. Cached until the account
-- changes or the source list is reloaded.
function Manga:loadSources(force)
    if Shared.sources and not force then return true end
    local api = self:api()
    local res = busy(_("Connecting to Suwayomi…"), function() return api:gql(Q_SOURCES) end)
    if not (res.ok and res.data and res.data.sources) then
        self:showError(res, function() self:open() end)
        return false
    end
    local list = {}
    for _i, src in ipairs(res.data.sources.nodes or {}) do
        if LANGS[src.lang] and src.id ~= "0" then list[#list + 1] = src end -- "0": local files
    end
    table.sort(list, function(a, b)
        local ra, rb = sourceRank(a), sourceRank(b)
        if ra ~= rb then return ra < rb end
        return sourceName(a) < sourceName(b)
    end)
    Shared.sources = list
    return true
end

function Manga:enabledSources()
    local off, out = settings().source_off, {}
    for _i, src in ipairs(Shared.sources or {}) do
        if not off[src.id] then out[#out + 1] = src end
    end
    return out
end

-- ── Home ────────────────────────────────────────────────────────────────────

function Manga:homeItems()
    return {
        { text = _("Search"), callback = function() self:showSearchDialog() end },
        { text = _("Downloads on the server"), callback = function() self:showDownloads() end },
        { text = _("Following"), callback = function() self:showFollowing() end },
        {
            text = _("Sources"),
            mandatory = T(_("%1 of %2"), #self:enabledSources(), #(Shared.sources or {})),
            callback = function() self:chooseSources() end,
        },
        {
            text = _("Account"),
            mandatory = settings().username or "",
            callback = function()
                self:editAccount(function()
                    self:closeMenu()
                    self:open()
                end)
            end,
        },
    }
end

function Manga:showHome()
    self:ensureMenu()
    self.stack = {}
    self.menu.paths = self.stack
    self.current = {
        title = _("Suwayomi"),
        items = self:homeItems(),
        subtitle = _("Manga · downloaded by the server to your library"),
    }
    self.menu:switchItemTable(self.current.title, self.current.items, nil, nil, self.current.subtitle)
end

function Manga:chooseSources()
    local function build()
        local off = settings().source_off
        local items = {}
        for _i, src in ipairs(Shared.sources or {}) do
            items[#items + 1] = {
                text = sourceName(src),
                mandatory = off[src.id] and _("off") or _("on"),
                callback = function()
                    off[src.id] = not off[src.id] or nil
                    saveSettings()
                    self:replace(build())
                end,
            }
        end
        if #items == 0 then
            items[1] = { text = _("The server has no English sources installed"), select_enabled = false }
        end
        return items
    end
    self:push(_("Sources"), build(), _("Tap a source to switch it on or off"))
    self.current.on_leave = function() self:replace(self:homeItems()) end
end

-- ── Search ──────────────────────────────────────────────────────────────────

function Manga:showSearchDialog()
    local dialog
    dialog = InputDialog:new{
        title = _("Search manga"),
        input = settings().last_query or "",
        input_hint = _("Title"),
        description = T(_("Searches %1 sources on the server."), #self:enabledSources()),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = util.trim(dialog:getInputText() or "")
                if q == "" then return end
                UIManager:close(dialog)
                settings().last_query = q
                saveSettings()
                self:runSearch(q)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Manga:runSearch(q)
    local sources = self:enabledSources()
    if #sources == 0 then
        UIManager:show(InfoMessage:new{ text = _("No sources are switched on.") })
        return
    end
    local api = self:api()
    Trapper:wrap(function()
        local completed, results = runInBackground(
            T(_("Searching %1 sources for “%2”…\n\nThis can take a minute. Tap to cancel."), #sources, q),
            function()
                local out = {}
                for i, src in ipairs(sources) do
                    local r = api:gql(Q_SEARCH, { s = src.id, q = q }, SEARCH_TIMEOUT)
                    local found = r.ok and r.data and r.data.fetchSourceManga
                    out[i] = {
                        mangas = found and found.mangas or nil,
                        error = not found and (r.error or "error") or nil,
                        need_login = r.need_login,
                    }
                end
                return out
            end)
        if not completed then return end
        results = results or {}
        if results[1] and results[1].need_login then
            self:showError(results[1], function() self:runSearch(q) end)
            return
        end
        local items, total = {}, 0
        for i, src in ipairs(sources) do
            local r = results[i] or { error = _("no answer") }
            local mangas = r.mangas or {}
            local header = r.error
                and T(_("%1: %2"), sourceName(src), shorten(r.error, 60))
                or T(_("%1 · %2"), sourceName(src), #mangas)
            items[#items + 1] = { text = "— " .. header .. " —", select_enabled = false }
            for _j, m in ipairs(mangas) do
                total = total + 1
                items[#items + 1] = {
                    text = m.title or _("Untitled"),
                    mandatory = m.inLibrary and _("following") or nil,
                    callback = function() self:showManga(m, src) end,
                }
            end
        end
        self:push(T(_("“%1”"), q), items, T(_("%1 results · %2 sources"), total, #sources))
    end)
end

-- ── Manga ───────────────────────────────────────────────────────────────────

-- Whether a chapter counts as already got: on this device when chapters are
-- saved here, else on the server. Chapters queued from here count too.
local function have(state, c)
    if state.queued[c.id] then return true end
    if settings().auto_save then return saver():isSaved(c.id) ~= nil end
    return c.isDownloaded
end

-- Chapters not got yet (see have()).
local function missing(state, chapters)
    local out = {}
    for _i, c in ipairs(chapters or state.chapters) do
        if not have(state, c) then out[#out + 1] = c end
    end
    return out
end

local function aboutText(state)
    local m, lines = state.manga, {}
    local function add(label, value)
        if value and value ~= "" then lines[#lines + 1] = label .. ": " .. value end
    end
    add(_("Title"), m.title)
    add(_("Author"), m.author)
    if m.artist ~= m.author then add(_("Artist"), m.artist) end
    if m.status then add(_("Status"), (m.status:lower():gsub("_", " "))) end
    if type(m.genre) == "table" and #m.genre > 0 then add(_("Genres"), table.concat(m.genre, ", ")) end
    add(_("Source"), sourceName(state.src))
    add(_("Chapters"), tostring(#state.chapters))
    if m.description and m.description ~= "" then
        lines[#lines + 1] = ""
        lines[#lines + 1] = util.htmlToPlainTextIfHtml(m.description)
    end
    return table.concat(lines, "\n")
end

function Manga:mangaSubtitle(state)
    local got = #state.chapters - #missing(state)
    local text = settings().auto_save and _("%1 chapters · %2 on this device · %3")
        or _("%1 chapters · %2 on the server · %3")
    return T(text, #state.chapters, got, sourceName(state.src))
end

function Manga:mangaItems(state)
    return {
        {
            text = _("About"),
            callback = function()
                UIManager:show(TextViewer:new{ title = state.manga.title or "", text = aboutText(state) })
            end,
        },
        {
            text = _("Download all chapters"),
            mandatory = T(_("%1 new"), #missing(state)),
            callback = function() self:confirmDownload(state, missing(state), _("all chapters")) end,
        },
        { text = _("Download the latest…"), callback = function() self:chooseLatest(state) end },
        { text = _("Choose chapters…"), callback = function() self:chooseChapters(state) end },
        {
            text = _("Follow new chapters"),
            mandatory = state.manga.inLibrary and _("on") or _("off"),
            callback = function() self:setFollow(state, not state.manga.inLibrary) end,
        },
    }
end

function Manga:showManga(m, src)
    local api = self:api()
    Trapper:wrap(function()
        local completed, res = runInBackground(
            T(_("Loading “%1”…\n\nTap to cancel."), m.title or ""),
            function()
                local r = api:gql(Q_MANGA, { id = m.id }, CHAPTER_TIMEOUT)
                return { ok = r.ok, error = r.error, need_login = r.need_login, data = r.data }
            end)
        if not completed then return end
        if not (res and res.ok and res.data) then
            self:showError(res, function() self:showManga(m, src) end)
            return
        end
        local manga = res.data.fetchManga and res.data.fetchManga.manga or m
        local chapters = res.data.fetchChapters and res.data.fetchChapters.chapters or {}
        sortChapters(chapters)
        local state = { manga = manga, chapters = chapters, src = src, queued = {} }
        self:push(manga.title or _("Manga"), self:mangaItems(state), self:mangaSubtitle(state))
        state.page = self.current
    end)
end

-- Back to the manga's own list (from a chapter picker) and redraw it.
function Manga:refreshManga(state)
    while self.current ~= state.page and #self.stack > 0 do
        self:goBack()
    end
    if self.current == state.page then
        self:replace(self:mangaItems(state), nil, self:mangaSubtitle(state))
    end
end

function Manga:chooseLatest(state)
    local items = {}
    local n_total = #state.chapters
    for _i, n in ipairs(LATEST_CHOICES) do
        if n <= n_total or n == LATEST_CHOICES[1] then
            local latest = {}
            for i = math.max(1, n_total - n + 1), n_total do latest[#latest + 1] = state.chapters[i] end
            local picked = missing(state, latest)
            local label = n == 1 and _("the latest chapter") or T(_("the latest %1 chapters"), n)
            items[#items + 1] = {
                text = n == 1 and _("Latest chapter") or T(_("Latest %1 chapters"), n),
                mandatory = T(_("%1 new"), #picked),
                callback = function() self:confirmDownload(state, picked, label) end,
            }
        end
    end
    self:push(_("Download the latest"), items, state.manga.title)
end

function Manga:chooseChapters(state)
    local sel = {}
    local function build()
        local count = 0
        for _k in pairs(sel) do count = count + 1 end
        local items = {
            {
                text = T(_("Download selected (%1)"), count),
                callback = function()
                    if count == 0 then return end
                    local picked = {}
                    for _i, c in ipairs(state.chapters) do
                        if sel[c.id] then picked[#picked + 1] = c end
                    end
                    self:confirmDownload(state, picked, T(_("%1 chosen chapters"), #picked))
                end,
            },
            {
                text = _("Clear selection"),
                callback = function()
                    sel = {}
                    self:replace(build())
                end,
                separator = true,
            },
        }
        for i = #state.chapters, 1, -1 do -- newest first
            local c = state.chapters[i]
            local got = have(state, c)
            local where
            if state.queued[c.id] then where = _("queued")
            elseif got and settings().auto_save then where = _("on this device")
            elseif c.isDownloaded then where = _("on server")
            end
            items[#items + 1] = {
                text = chapterLabel(c),
                mandatory = sel[c.id] and "✓" or where,
                callback = function()
                    if got then return end
                    sel[c.id] = not sel[c.id] or nil
                    self:replace(build())
                end,
            }
        end
        return items
    end
    self:push(_("Choose chapters"), build(), _("Tap chapters, then Download selected"))
end

function Manga:confirmDownload(state, chapters, label)
    local save_here = settings().auto_save
    if #chapters == 0 then
        notify(save_here and _("Those chapters are already on this device.")
            or _("Those chapters are already on the server."))
        return
    end
    local function go(follow)
        -- Chapters the server already has are only saved here, not queued.
        local ids = {}
        for _i, c in ipairs(chapters) do
            if not c.isDownloaded then ids[#ids + 1] = c.id end
        end
        local api = self:api()
        local res = busy(_("Sending to Suwayomi…"), function()
            local r = #ids > 0 and api:gql(Q_ENQUEUE, { ids = ids }) or { ok = true }
            if r.ok and follow then
                r.followed = api:gql(Q_FOLLOW, { id = state.manga.id, on = true }).ok
            end
            return r
        end)
        if not res.ok then
            self:showError(res, function() self:confirmDownload(state, chapters, label) end)
            return
        end
        for _i, c in ipairs(chapters) do state.queued[c.id] = true end
        if res.followed then state.manga.inLibrary = true end
        if save_here then
            saver():watch(state.manga.title, chapters)
            notify(T(_("Getting %1 chapters. They're saved to this device when ready."), #chapters))
        else
            notify(T(_("Queued %1 chapters on the server."), #chapters))
        end
        self:refreshManga(state)
    end
    local text = save_here
        and T(_("Download %1 of “%2”?\n\n%3 chapters from %4. They're saved to this device when ready."),
            label, state.manga.title or "", #chapters, sourceName(state.src))
        or T(_("Download %1 of “%2” on the server?\n\n%3 chapters from %4. They appear in your library when done."),
            label, state.manga.title or "", #chapters, sourceName(state.src))
    if state.manga.inLibrary then
        UIManager:show(ConfirmBox:new{
            text = text,
            ok_text = _("Download"),
            ok_callback = function() go(false) end,
        })
    else
        UIManager:show(MultiConfirmBox:new{
            text = text .. "\n\n" .. _("Also follow it, so new chapters download automatically?"),
            choice1_text = _("Download"),
            choice1_callback = function() go(false) end,
            choice2_text = _("Download + follow"),
            choice2_callback = function() go(true) end,
        })
    end
end

function Manga:setFollow(state, on)
    local api = self:api()
    local res = busy(on and _("Following…") or _("Unfollowing…"), function()
        return api:gql(Q_FOLLOW, { id = state.manga.id, on = on })
    end)
    if not res.ok then
        self:showError(res, function() self:setFollow(state, on) end)
        return
    end
    state.manga.inLibrary = on
    notify(on and _("New chapters will download automatically.") or _("No longer following."))
    self:replace(self:mangaItems(state), nil, self:mangaSubtitle(state))
end

-- ── Downloads on the server ─────────────────────────────────────────────────

local function downloadState(d)
    if d.state == "DOWNLOADING" then
        return T(_("%1 %"), math.floor((tonumber(d.progress) or 0) * 100))
    end
    return ({ QUEUED = _("queued"), ERROR = _("failed"), FINISHED = _("done") })[d.state] or d.state
end

function Manga:showDownloads(refresh)
    local api = self:api()
    local res = busy(_("Loading downloads…"), function() return api:gql(Q_DOWNLOADS) end)
    local st = res.ok and res.data and res.data.downloadStatus
    if not st then
        self:showError(res, function() self:showDownloads(refresh) end)
        return
    end
    local queue = st.queue or {}
    local items = {
        { text = _("Refresh"), callback = function() self:showDownloads(true) end },
    }
    if st.state ~= "STARTED" and #queue > 0 then
        items[#items + 1] = {
            text = _("Start downloading"),
            callback = function()
                local r = busy(_("Starting…"), function() return api:gql(Q_START, nil, 45) end)
                if not r.ok then self:showError(r) return end
                self:showDownloads(true)
            end,
        }
    end
    items[#items].separator = true
    for _i, d in ipairs(queue) do
        items[#items + 1] = {
            text = T("%1 — %2", d.manga and d.manga.title or "?", d.chapter and d.chapter.name or "?"),
            mandatory = downloadState(d),
            select_enabled = false,
        }
    end
    if #queue == 0 then
        items[#items + 1] = { text = _("Nothing is waiting to download"), select_enabled = false }
    end
    local subtitle = T(_("%1 in the queue · %2"), #queue, st.state == "STARTED" and _("running") or _("stopped"))
    if refresh and self.current and self.current.is_downloads then
        self:replace(items, nil, subtitle)
    else
        self:push(_("Downloads on the server"), items, subtitle)
        self.current.is_downloads = true
    end
end

-- ── Following ───────────────────────────────────────────────────────────────

function Manga:showFollowing()
    local api = self:api()
    local res = busy(_("Loading…"), function() return api:gql(Q_FOLLOWING) end)
    local nodes = res.ok and res.data and res.data.mangas and res.data.mangas.nodes
    if not nodes then
        self:showError(res, function() self:showFollowing() end)
        return
    end
    table.sort(nodes, function(a, b) return (a.title or ""):lower() < (b.title or ""):lower() end)
    local items = {}
    for _i, m in ipairs(nodes) do
        items[#items + 1] = {
            text = m.title or _("Untitled"),
            mandatory = T(_("%1 on server"), m.downloadCount or 0),
            callback = function() self:showManga(m, m.source) end,
        }
    end
    if #items == 0 then
        items[1] = { text = _("Not following anything yet"), select_enabled = false }
    end
    self:push(_("Following"), items, _("New chapters download automatically"))
end

-- ── Account ─────────────────────────────────────────────────────────────────

function Manga:editAccount(on_done, title)
    local s = settings()
    local dialog
    dialog = MultiInputDialog:new{
        title = title or _("Suwayomi server"),
        fields = {
            { description = _("Server address"), text = s.server_url or "", hint = "https://suwayomi.example.com" },
            { description = _("Username"), text = s.username or "", hint = _("Username") },
            { description = _("Password"), text = s.password or "", hint = _("Password"), text_type = "password" },
        },
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local f = dialog:getFields()
                s.server_url = util.trim(f[1] or ""):gsub("/+$", "")
                s.username = util.trim(f[2] or "")
                s.password = f[3] or ""
                saveSettings()
                Shared.sources = nil
                UIManager:close(dialog)
                if on_done then on_done() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Manga:addToMainMenu(menu_items)
    menu_items.manga = {
        text = _("Suwayomi (manga)"),
        sorting_hint = "search",
        sub_item_table = {
            {
                text = _("Search manga"),
                callback = function(touchmenu)
                    if touchmenu then touchmenu:closeMenu() end
                    self:open(function() self:showSearchDialog() end)
                end,
            },
            {
                text = _("Downloads on the server"),
                callback = function(touchmenu)
                    if touchmenu then touchmenu:closeMenu() end
                    self:open(function() self:showDownloads() end)
                end,
            },
            {
                text = _("Following"),
                callback = function(touchmenu)
                    if touchmenu then touchmenu:closeMenu() end
                    self:open(function() self:showFollowing() end)
                end,
                separator = true,
            },
            {
                text = _("Save chapters to this device"),
                help_text = _("Once the server has a chapter you asked for, save it here and offer to open it."),
                checked_func = function() return settings().auto_save end,
                keep_menu_open = true,
                callback = function()
                    local s = settings()
                    s.auto_save = not s.auto_save
                    saveSettings()
                end,
            },
            {
                text_func = function()
                    return T(_("Server: %1"), settings().server_url or _("not set"))
                end,
                keep_menu_open = true,
                callback = function(touchmenu)
                    self:editAccount(function() if touchmenu then touchmenu:updateItems() end end)
                end,
            },
        },
    }
end

return Manga
