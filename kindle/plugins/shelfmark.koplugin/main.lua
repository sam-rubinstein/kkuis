--[[--
Shelfmark for KOReader.

Search a Shelfmark server's metadata providers, list releases from its
release sources, queue a download, and save the finished file to this device.
Only e-books for now: every request uses content_type = "ebook".

Nothing about the server is hard-coded: metadata providers, their search
fields and sort options, release sources and allowed formats are all read
from the server (/api/metadata/providers, /api/metadata/config,
/api/release-sources, /api/config).
]]

local ConfirmBox = require("ui/widget/confirmbox")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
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

local Api = require("shelfmark_api")

local SETTINGS_KEY = "shelfmark"
local CONTENT_TYPE = "ebook"
local PAGE_SIZE = 20
local POLL_SECONDS = 10
local WATCH_LIMIT_SECONDS = 2 * 60 * 60

-- Order and names for the download queue groups in /api/status.
local STATUS_GROUPS = {
    { key = "downloading", label = _("Downloading") },
    { key = "locating",    label = _("Finding file") },
    { key = "resolving",   label = _("Resolving") },
    { key = "queued",      label = _("Queued") },
    { key = "error",       label = _("Failed") },
    { key = "complete",    label = _("Done") },
    { key = "cancelled",   label = _("Cancelled") },
}
local ACTIVE_GROUPS = { downloading = true, locating = true, resolving = true, queued = true }

-- State shared by the file manager's and the reader's plugin instances.
local Shared = {
    session_password = nil, -- typed at login, kept in memory only
    info = nil,             -- server info, see loadServerInfo()
    watching = {},          -- task id -> { title = ..., since = os.time() }
    poll_scheduled = false,
}

local Shelfmark = WidgetContainer:extend{
    name = "shelfmark",
    is_doc_only = false,
}

-- ── Settings ────────────────────────────────────────────────────────────────

local function settings()
    local s = G_reader_settings:readSetting(SETTINGS_KEY)
    if type(s) ~= "table" then
        s = {}
        G_reader_settings:saveSetting(SETTINGS_KEY, s)
    end
    s.cookies = s.cookies or {}
    s.saved = s.saved or {}
    s.last_search = s.last_search or {}
    s.sort = s.sort or {}
    if s.auto_save == nil then s.auto_save = true end
    return s
end

local function saveSettings()
    G_reader_settings:saveSetting(SETTINGS_KEY, settings())
end

local function downloadDir()
    local s = settings()
    local dir = s.download_dir or require("apps/filemanager/filemanagerutil").getHomeFolder()
    return (dir:gsub("/+$", ""))
end

local function nonEmpty(v)
    if v == nil then return nil end
    v = tostring(v)
    if v == "" then return nil end
    return v
end

local function joinAuthors(book)
    if type(book.authors) == "table" and #book.authors > 0 then
        return table.concat(book.authors, ", ")
    end
    return nonEmpty(book.author)
end

-- Formats left out of release lists (lower case). AZW3 by default.
local function hiddenFormats()
    local hidden = settings().hidden_formats
    if type(hidden) ~= "table" then return { azw3 = true } end
    return hidden
end

local function hiddenFormatsLabel()
    local list = {}
    for f, on in pairs(hiddenFormats()) do
        if on then list[#list + 1] = f:upper() end
    end
    table.sort(list)
    if #list == 0 then return _("none") end
    return table.concat(list, ", ")
end

-- Chosen language codes, or nil for all languages. Until the user picks,
-- the server's default languages are used, like the web app.
local function selectedLanguages()
    local chosen = settings().languages
    if chosen == "all" then return nil end
    if type(chosen) == "table" and #chosen > 0 then return chosen end
    local default = Shared.info and Shared.info.config.default_language
    if type(default) == "table" and #default > 0 then return default end
    if type(default) == "string" and default ~= "" then return { default } end
    return nil
end

local function languagesLabel()
    local langs = selectedLanguages()
    if not langs then return _("All") end
    local codes = {}
    for i, code in ipairs(langs) do codes[i] = code:upper() end
    return table.concat(codes, ", ")
end

-- Language code or name (lower case) -> code.
local function languageMap()
    local map = {}
    for _i, lang in ipairs(Shared.info.config.book_languages or {}) do
        local code = lang.code:lower()
        map[code] = code
        if lang.language then map[lang.language:lower()] = code end
    end
    return map
end

-- Same rule as the web app: all of a release's languages must be chosen.
-- Releases without a language are always shown.
local function languageMatches(rel_lang, langs, map)
    if not langs or not nonEmpty(rel_lang) then return true end
    local wanted = {}
    for _i, code in ipairs(langs) do
        local k = code:lower()
        wanted[map[k] or k] = true
    end
    for part in rel_lang:gmatch("[^,/+&]+") do
        local p = util.trim(part):lower()
        if p ~= "" and not wanted[map[p] or p] then return false end
    end
    return true
end

-- ── Plugin setup ────────────────────────────────────────────────────────────

function Shelfmark:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function Shelfmark:onDispatcherRegisterActions()
    Dispatcher:registerAction("shelfmark_open", {
        category = "none",
        event = "ShelfmarkOpen",
        title = _("Shelfmark: search"),
        general = true,
    })
    Dispatcher:registerAction("shelfmark_downloads", {
        category = "none",
        event = "ShelfmarkDownloads",
        title = _("Shelfmark: downloads"),
        general = true,
    })
end

function Shelfmark:onShelfmarkOpen()
    self:open()
    return true
end

function Shelfmark:onShelfmarkDownloads()
    self:open(function() self:showDownloads() end)
    return true
end

function Shelfmark:api()
    local s = settings()
    local cafile = Api.pickCafile((self.path or ".") .. "/shelfmark_roots.pem")
    return Api.new{
        base_url = s.server_url,
        cafile = cafile,
        cookies = s.cookies,
        on_cookies = saveSettings,
        username = s.username,
        password = s.password or Shared.session_password,
        basic_user = s.basic_user,
        basic_pass = s.basic_pass,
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
        logger.err("Shelfmark:", res)
        return { ok = false, error = tostring(res) }
    end
    return res
end

-- Run `task` in a separate process (inside Trapper:wrap) while a centered
-- message shows; tapping the message cancels it. Trapper's own message
-- widget sits at the bottom of the screen, hence our InfoMessage.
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

function Shelfmark:showError(res, retry)
    if res and res.need_login then
        self:showLogin(retry)
        return
    end
    UIManager:show(InfoMessage:new{
        text = T(_("Shelfmark: %1"), res and res.error or _("unknown error")),
    })
end

-- ── Menu window with back navigation ────────────────────────────────────────

function Shelfmark:ensureMenu()
    if self.menu then return end
    self.stack = {}
    self.menu = Menu:new{
        title = _("Shelfmark"),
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

function Shelfmark:closeMenu()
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
function Shelfmark:push(title, items, subtitle)
    self:ensureMenu()
    if self.current then
        self.current.itemnumber = firstItemOnPage(self.menu)
        table.insert(self.stack, self.current)
    end
    self.current = { title = title, items = items, subtitle = subtitle or "" }
    self.menu:switchItemTable(title, items, nil, nil, subtitle or "")
end

-- Replace the items of the current list (keeps the page when possible).
function Shelfmark:replace(items, itemnumber, subtitle)
    if not (self.menu and self.current) then return end
    self.current.items = items
    if subtitle then self.current.subtitle = subtitle end
    self.menu:switchItemTable(nil, items, itemnumber or firstItemOnPage(self.menu), nil, subtitle)
end

-- A list can set `on_leave` (run after going back from it), e.g. to
-- refresh the list below after a setting changed.
function Shelfmark:goBack()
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

-- ── Session and server info ─────────────────────────────────────────────────

function Shelfmark:open(then_do)
    local api = self:api()
    if not api:isConfigured() then
        self:editServer(function() self:open(then_do) end)
        return
    end
    NetworkMgr:runWhenOnline(function()
        self:withSession(function()
            if not self:loadServerInfo() then return end
            self:showHome()
            if then_do then then_do() end
        end)
    end)
end

function Shelfmark:withSession(callback)
    local api = self:api()
    local res = busy(_("Connecting to Shelfmark…"), function()
        return api:raw("GET", "/api/auth/check")
    end)
    if not res.ok then
        self:showError(res)
        return
    end
    local data = res.data or {}
    if data.authenticated or data.auth_required == false then
        self.username = data.username
        callback()
        return
    end
    if api.password then
        local login = busy(_("Logging in…"), function() return api:login() end)
        if login.ok then
            self.username = api.username
            callback()
            return
        end
    end
    self:showLogin(function() self:withSession(callback) end)
end

-- True when the session is valid (logging in again with a known password if
-- needed). Otherwise asks for the password and runs `retry` after login.
function Shelfmark:ensureAuthenticated(api, retry)
    local res = api:raw("GET", "/api/auth/check")
    if not res.ok then
        self:showError(res)
        return false
    end
    local data = res.data or {}
    if data.authenticated or data.auth_required == false then return true end
    if api.password and api:login().ok then return true end
    self:showLogin(retry)
    return false
end

function Shelfmark:showLogin(on_success)
    local s = settings()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Log in to Shelfmark"),
        fields = {
            { description = _("Username"), text = s.username or "", hint = _("Username") },
            { description = _("Password"), text = "", hint = _("Password"), text_type = "password" },
        },
        buttons = {{
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = _("Log in"),
                is_enter_default = true,
                callback = function()
                    local fields = dialog:getFields()
                    local username, password = fields[1], fields[2]
                    if username == "" or password == "" then return end
                    UIManager:close(dialog)
                    NetworkMgr:runWhenOnline(function()
                        local api = self:api()
                        local res = busy(_("Logging in…"), function()
                            return api:login(username, password)
                        end)
                        if not res.ok then
                            UIManager:show(InfoMessage:new{
                                text = T(_("Login failed: %1"), res.error or ""),
                            })
                            return
                        end
                        local st = settings()
                        st.username = username
                        Shared.session_password = password
                        if st.remember_password then st.password = password end
                        saveSettings()
                        self.username = username
                        if on_success then on_success() end
                    end)
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Shelfmark:logout()
    local api = self:api()
    NetworkMgr:runWhenOnline(function()
        busy(_("Logging out…"), function() return api:logout() end)
    end)
    local s = settings()
    s.cookies = {}
    s.password = nil
    Shared.session_password = nil
    Shared.info = nil
    saveSettings()
    self:closeMenu()
    notify(_("Logged out of Shelfmark"))
end

local function byEnabled(list)
    local out = {}
    for _i, p in ipairs(list or {}) do
        if p.enabled ~= false and p.available ~= false then out[#out + 1] = p end
    end
    return out
end

local function supportsContent(source)
    for _i, t in ipairs(source.supported_content_types or {}) do
        if t == CONTENT_TYPE then return true end
    end
    return false
end

-- Read everything the UI offers from the server. Cached until logout or
-- "Reload server settings".
function Shelfmark:loadServerInfo(force)
    if Shared.info and not force then return true end
    local api = self:api()
    local res = busy(_("Loading Shelfmark settings…"), function()
        local out = {
            config = api:get("/api/config"),
            providers = api:get("/api/metadata/providers"),
            sources = api:get("/api/release-sources"),
        }
        return out
    end)
    for _i, key in ipairs({ "config", "providers", "sources" }) do
        local r = res[key]
        if not (r and r.ok and r.data) then
            self:showError(r or res)
            return false
        end
    end
    local info = {
        config = res.config.data,
        providers = byEnabled(res.providers.data.providers),
        configured_provider = res.providers.data.configured_provider,
        sources = {},
    }
    for _i, src in ipairs(res.sources.data) do
        if src.enabled ~= false and supportsContent(src) then
            info.sources[#info.sources + 1] = src
        end
    end
    -- The server's default source first, the rest in server order.
    local default_source = info.config.default_release_source
    for i, src in ipairs(info.sources) do
        if src.name == default_source and i > 1 then
            table.insert(info.sources, 1, table.remove(info.sources, i))
            break
        end
    end
    Shared.info = info
    return self:loadProviderConfig()
end

function Shelfmark:currentProvider()
    local info = Shared.info
    local chosen = settings().provider
    for _i, p in ipairs(info.providers) do
        if p.name == chosen then return p end
    end
    for _i, p in ipairs(info.providers) do
        if p.name == info.configured_provider then return p end
    end
    return info.providers[1]
end

function Shelfmark:loadProviderConfig()
    local provider = self:currentProvider()
    if not provider then
        UIManager:show(InfoMessage:new{ text = _("Shelfmark has no metadata provider enabled.") })
        return false
    end
    local api = self:api()
    local res = busy(_("Loading search options…"), function()
        return api:get("/api/metadata/config", { content_type = CONTENT_TYPE, provider = provider.name })
    end)
    if not (res.ok and res.data) then
        self:showError(res)
        return false
    end
    Shared.info.pconfig = res.data
    return true
end

function Shelfmark:currentSort()
    local pconfig = Shared.info.pconfig or {}
    local provider = self:currentProvider()
    local wanted = provider and settings().sort[provider.name]
    for _i, opt in ipairs(pconfig.sort_options or {}) do
        if opt.value == wanted then return opt end
    end
    local default = pconfig.default_sort or Shared.info.config.metadata_default_sort
    for _i, opt in ipairs(pconfig.sort_options or {}) do
        if opt.value == default then return opt end
    end
    return (pconfig.sort_options or {})[1]
end

-- ── Home ────────────────────────────────────────────────────────────────────

function Shelfmark:homeItems()
    local info = Shared.info
    local provider = self:currentProvider()
    local sort = self:currentSort()
    local items = {
        {
            text = _("Search"),
            callback = function() self:showSearchDialog() end,
        },
    }
    for _i, field in ipairs(info.pconfig.search_fields or {}) do
        if field.type == "DynamicSelectSearchField" or type(field.options) == "table" then
            items[#items + 1] = {
                text = T(_("Browse by %1"), field.label or field.key),
                callback = function() self:browseField(field) end,
            }
        end
    end
    items[#items + 1] = {
        text = _("Metadata source"),
        mandatory = provider and (provider.display_name or provider.name) or "",
        callback = function() self:chooseProvider() end,
    }
    if sort then
        items[#items + 1] = {
            text = _("Sort results"),
            mandatory = sort.label or sort.value,
            callback = function() self:chooseSort() end,
        }
    end
    items[#items + 1] = {
        text = _("Languages"),
        mandatory = languagesLabel(),
        callback = function() self:chooseLanguages(function() self:replace(self:homeItems()) end) end,
    }
    items[#items + 1] = {
        text = _("Hidden formats"),
        mandatory = hiddenFormatsLabel(),
        callback = function() self:chooseFormats(function() self:replace(self:homeItems()) end) end,
    }
    items[#items + 1] = {
        text = _("Save books to"),
        mandatory = downloadDir(),
        callback = function()
            self:chooseDownloadDir(nil, function() self:replace(self:homeItems()) end)
        end,
    }
    items[#items + 1] = {
        text = _("Downloads"),
        callback = function() self:showDownloads() end,
    }
    items[#items + 1] = {
        text = _("Account"),
        mandatory = self.username or settings().username or "",
        callback = function() self:accountMenu() end,
    }
    return items
end

function Shelfmark:showHome()
    self:ensureMenu()
    self.stack = {}
    self.menu.paths = self.stack
    local provider = self:currentProvider()
    self.current = {
        title = _("Shelfmark"),
        items = self:homeItems(),
        subtitle = provider and T(_("Books · %1"), provider.display_name or provider.name) or "",
    }
    self.menu:switchItemTable(self.current.title, self.current.items, nil, nil, self.current.subtitle)
end

function Shelfmark:chooseProvider()
    local current = self:currentProvider()
    local items = {}
    for _i, p in ipairs(Shared.info.providers) do
        items[#items + 1] = {
            text = p.display_name or p.name,
            mandatory = (current and p.name == current.name) and "✓" or nil,
            callback = function()
                settings().provider = p.name
                saveSettings()
                if self:loadProviderConfig() then self:showHome() end
            end,
        }
    end
    self:push(_("Metadata source"), items)
end

function Shelfmark:chooseSort()
    local provider = self:currentProvider()
    local current = self:currentSort()
    local items = {}
    for _i, opt in ipairs(Shared.info.pconfig.sort_options or {}) do
        items[#items + 1] = {
            text = opt.label or opt.value,
            mandatory = (current and opt.value == current.value) and "✓" or nil,
            callback = function()
                settings().sort[provider.name] = opt.value
                saveSettings()
                self:showHome()
            end,
        }
    end
    self:push(_("Sort results"), items)
end

-- Formats the server accepts; marked ones are hidden from release lists.
-- `on_leave` runs when going back.
function Shelfmark:chooseFormats(on_leave)
    local function build()
        local hidden = hiddenFormats()
        local items = {}
        for _i, f in ipairs(Shared.info.config.supported_formats or {}) do
            f = f:lower()
            items[#items + 1] = {
                text = f:upper(),
                mandatory = hidden[f] and _("hidden") or nil,
                callback = function()
                    local new = {}
                    for k, on in pairs(hiddenFormats()) do if on then new[k] = true end end
                    new[f] = not new[f] or nil
                    settings().hidden_formats = new
                    saveSettings()
                    self:replace(build())
                end,
            }
        end
        return items
    end
    self:push(_("Hidden formats"), build(), _("Tap a format to hide or show it"))
    self.current.on_leave = on_leave
end

-- Languages from the server's list, chosen ones first. `on_leave` runs when
-- going back, only if the choice changed.
function Shelfmark:chooseLanguages(on_leave)
    local before = languagesLabel()
    local function setChosen(value)
        settings().languages = value
        saveSettings()
    end
    local function build()
        local langs = selectedLanguages()
        local chosen = {}
        for _i, code in ipairs(langs or {}) do chosen[code:lower()] = true end
        local default = Shared.info.config.default_language
        if type(default) == "string" then default = { default } end
        local items = {
            {
                text = _("All languages"),
                mandatory = not langs and "✓" or nil,
                callback = function() setChosen("all"); self:replace(build()) end,
            },
        }
        if type(default) == "table" and #default > 0 then
            local codes = {}
            for i, c in ipairs(default) do codes[i] = c:upper() end
            items[#items + 1] = {
                text = _("Server default"),
                mandatory = table.concat(codes, ", "),
                callback = function() setChosen(nil); self:replace(build()) end,
            }
        end
        items[#items].separator = true
        local on, off = {}, {}
        for _i, lang in ipairs(Shared.info.config.book_languages or {}) do
            local list = chosen[lang.code:lower()] and on or off
            list[#list + 1] = lang
        end
        table.sort(off, function(a, b) return (a.language or a.code) < (b.language or b.code) end)
        for _i, group in ipairs({ on, off }) do
            for _j, lang in ipairs(group) do
                local code = lang.code:lower()
                items[#items + 1] = {
                    text = lang.language or code,
                    mandatory = chosen[code] and ("✓ " .. code:upper()) or code:upper(),
                    callback = function()
                        local list = {}
                        for _k, c in ipairs(selectedLanguages() or {}) do
                            if c:lower() ~= code then list[#list + 1] = c:lower() end
                        end
                        if not chosen[code] then list[#list + 1] = code end
                        setChosen(#list > 0 and list or "all")
                        self:replace(build())
                    end,
                }
            end
        end
        return items
    end
    self:push(_("Languages"), build(), _("Releases in other languages are hidden"))
    self.current.on_leave = function()
        if on_leave and languagesLabel() ~= before then on_leave() end
    end
end

function Shelfmark:accountMenu()
    local s = settings()
    local items = {
        { text = _("Server"), mandatory = s.server_url or "", callback = function()
            self:editServer(function() Shared.info = nil; self:closeMenu(); self:open() end)
        end },
        { text = _("Reload server settings"), callback = function()
            if self:loadServerInfo(true) then self:showHome() end
        end },
        { text = _("Log out"), callback = function()
            UIManager:show(ConfirmBox:new{
                text = _("Log out of Shelfmark on this device?"),
                ok_text = _("Log out"),
                ok_callback = function() self:logout() end,
            })
        end },
    }
    self:push(T(_("Account: %1"), self.username or s.username or ""), items)
end

-- ── Search ──────────────────────────────────────────────────────────────────

local function textFields(pconfig)
    local fields = {}
    for _i, f in ipairs(pconfig.search_fields or {}) do
        if f.type == "TextSearchField" then fields[#fields + 1] = f end
    end
    return fields
end

function Shelfmark:showSearchDialog()
    local provider = self:currentProvider()
    local fields_def = textFields(Shared.info.pconfig)
    local last = settings().last_search[provider.name] or {}
    local fields = {
        { description = _("Any field"), text = last.query or "", hint = _("Title, author, ISBN…") },
    }
    for _i, f in ipairs(fields_def) do
        fields[#fields + 1] = {
            description = f.label or f.key,
            text = last[f.key] or "",
            hint = nonEmpty(f.placeholder) or f.description or f.label,
        }
    end
    local dialog
    dialog = MultiInputDialog:new{
        title = T(_("Search %1"), provider.display_name or provider.name),
        fields = fields,
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Clear"), callback = function()
                settings().last_search[provider.name] = {}
                saveSettings()
                UIManager:close(dialog)
                self:showSearchDialog()
            end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local values = dialog:getFields()
                local params, parts = {}, {}
                local q = util.trim(values[1] or "")
                if q ~= "" then params.query = q; parts[#parts + 1] = q end
                for i, f in ipairs(fields_def) do
                    local v = util.trim(values[i + 1] or "")
                    if v ~= "" then
                        params[f.key] = v
                        parts[#parts + 1] = (f.label or f.key) .. ": " .. v
                    end
                end
                if #parts == 0 then return end
                UIManager:close(dialog)
                settings().last_search[provider.name] = params
                saveSettings()
                self:runSearch(params, table.concat(parts, " · "))
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Fields that pick from a list (e.g. Hardcover lists).
function Shelfmark:browseField(field)
    local function showOptions(options)
        local items = {}
        local group
        for _i, opt in ipairs(options) do
            local label = opt.label or tostring(opt.value)
            if opt.group and opt.group ~= group then
                group = opt.group
                items[#items + 1] = { text = "— " .. group .. " —", select_enabled = false }
            end
            items[#items + 1] = {
                text = label,
                callback = function()
                    self:runSearch({ [field.key] = tostring(opt.value) }, (field.label or field.key) .. ": " .. label)
                end,
            }
        end
        if #items == 0 then
            items[1] = { text = _("Nothing to browse"), select_enabled = false }
        end
        self:push(field.label or field.key, items)
    end

    if type(field.options) == "table" then
        showOptions(field.options)
        return
    end
    local api = self:api()
    local endpoint = field.options_endpoint or ""
    local path, query = endpoint:match("^([^?]+)%??(.*)$")
    local params = {}
    for k, v in (query or ""):gmatch("([^&=]+)=([^&]*)") do
        params[k] = v:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    end
    local res = busy(_("Loading…"), function() return api:get(path, params) end)
    if not (res.ok and res.data) then
        self:showError(res, function() self:browseField(field) end)
        return
    end
    showOptions(res.data.options or {})
end

local function bookLine(book)
    local title = book.title or _("Unknown title")
    if nonEmpty(book.series_name) then
        local pos = book.series_position and (" #" .. tostring(book.series_position)) or ""
        title = title .. " (" .. book.series_name .. pos .. ")"
    end
    local authors = joinAuthors(book)
    if authors then title = title .. " — " .. authors end
    return title
end

function Shelfmark:runSearch(params, label)
    local state = { params = params, label = label, page = 0, books = {}, has_more = true }
    self:loadMore(state, true)
end

function Shelfmark:searchItems(state)
    local items = {}
    for _i, book in ipairs(state.books) do
        items[#items + 1] = {
            text = bookLine(book),
            mandatory = book.publish_year and tostring(book.publish_year) or nil,
            callback = function() self:showBook(book) end,
        }
    end
    if state.has_more then
        items[#items + 1] = {
            text = _("More results…"),
            callback = function() self:loadMore(state, false) end,
        }
    end
    if #items == 0 then
        items[1] = { text = _("No books found"), select_enabled = false }
    end
    return items
end

function Shelfmark:loadMore(state, first)
    local provider = self:currentProvider()
    local sort = self:currentSort()
    local query = {
        limit = PAGE_SIZE,
        sort = sort and sort.value or nil,
        page = state.page + 1,
        content_type = CONTENT_TYPE,
        provider = provider.name,
    }
    for k, v in pairs(state.params) do query[k] = v end
    local api = self:api()
    local res = busy(_("Searching…"), function() return api:get("/api/metadata/search", query, 60) end)
    if not (res.ok and res.data) then
        self:showError(res, function() self:loadMore(state, first) end)
        return
    end
    local before = #state.books
    state.page = tonumber(res.data.page) or query.page
    state.has_more = res.data.has_more and true or false
    state.total = res.data.total_found
    for _i, book in ipairs(res.data.books or {}) do
        state.books[#state.books + 1] = book
    end
    local subtitle = state.total and T(_("%1 books · %2"), state.total, provider.display_name or provider.name)
        or (provider.display_name or provider.name)
    if first then
        self:push(state.label, self:searchItems(state), subtitle)
    else
        self:replace(self:searchItems(state), before + 1, subtitle)
    end
end

-- ── Book ────────────────────────────────────────────────────────────────────

local function aboutText(book)
    local lines = {}
    local function add(label, value)
        value = nonEmpty(value)
        if value then lines[#lines + 1] = label .. ": " .. value end
    end
    add(_("Title"), book.title)
    add(_("Subtitle"), book.subtitle)
    add(_("Author"), joinAuthors(book))
    add(_("Published"), book.publish_year)
    if nonEmpty(book.series_name) then
        local s = book.series_name
        if book.series_position then
            s = T(_("#%1 of %2"), book.series_position, book.series_count or "?") .. " · " .. s
        end
        add(_("Series"), s)
    end
    add(_("Publisher"), book.publisher)
    add(_("ISBN"), book.isbn_13 or book.isbn_10)
    for _i, f in ipairs(book.display_fields or {}) do
        add(f.label or "", f.value)
    end
    local desc = nonEmpty(book.description)
    if desc then
        lines[#lines + 1] = ""
        lines[#lines + 1] = util.htmlToPlainTextIfHtml(desc)
    end
    add("\n" .. _("Source"), book.source_url)
    return table.concat(lines, "\n")
end

function Shelfmark:showBook(book)
    -- Search results can be partial; the book endpoint has series etc.
    local api = self:api()
    local res = busy(_("Loading book…"), function()
        return api:get("/api/metadata/book/" .. book.provider .. "/" .. book.provider_id)
    end)
    if res.ok and type(res.data) == "table" and res.data.title then
        book = res.data
    end
    local items = {
        {
            text = _("About this book"),
            callback = function()
                UIManager:show(TextViewer:new{ title = book.title or "", text = aboutText(book) })
            end,
        },
    }
    for _i, src in ipairs(Shared.info.sources) do
        items[#items + 1] = {
            text = T(_("Find releases: %1"), src.display_name or src.name),
            callback = function() self:findReleases(book, src) end,
        }
    end
    if #Shared.info.sources == 0 then
        items[#items + 1] = { text = _("No release sources are enabled for books"), select_enabled = false }
    end
    local sub = {}
    sub[#sub + 1] = joinAuthors(book)
    sub[#sub + 1] = book.publish_year and tostring(book.publish_year) or nil
    self:push(book.title or _("Book"), items, table.concat(sub, " · "))
end

-- ── Releases ────────────────────────────────────────────────────────────────

local function releaseFormat(rel)
    local f = nonEmpty(rel.format)
    if not f or f:lower() == "unknown" then return nil end
    return f:lower()
end

local function releaseDetails(rel)
    local parts = {}
    parts[#parts + 1] = releaseFormat(rel) and releaseFormat(rel):upper() or "?"
    if nonEmpty(rel.size) then parts[#parts + 1] = rel.size end
    if nonEmpty(rel.language) then parts[#parts + 1] = rel.language:upper() end
    local extra = rel.extra or {}
    if tonumber(extra.downloads) and tonumber(extra.downloads) > 0 then
        parts[#parts + 1] = "↓" .. extra.downloads
    elseif tonumber(rel.seeders) then
        parts[#parts + 1] = T(_("%1 seeds"), rel.seeders)
    end
    return table.concat(parts, " · ")
end

-- Search a release source. `expand` adds results from a wider search;
-- otherwise the list is replaced (first search, new terms or languages).
function Shelfmark:fetchReleases(state, expand)
    local book, src = state.book, state.src
    local langs = selectedLanguages()
    local query = {
        provider = book.provider,
        book_id = book.provider_id,
        source = src.name,
        title = book.title,
        author = joinAuthors(book),
        content_type = CONTENT_TYPE,
        expand_search = expand and "true" or nil,
        languages = langs and table.concat(langs, ",") or nil,
        manual_query = state.manual_query,
    }
    local timeout = (tonumber(Shared.info.config.release_search_timeout) or 300) + 30
    local api = self:api()
    -- Make sure the session is alive here: the search runs in a separate
    -- process, which can't hand a renewed cookie back.
    if not self:ensureAuthenticated(api, function() self:fetchReleases(state, expand) end) then
        return
    end
    Trapper:wrap(function()
        local completed, res = runInBackground(
            T(_("Searching %1 for “%2”…\n\nThis can take a minute. Tap to cancel."),
                src.display_name or src.name, state.manual_query or book.title or ""),
            function()
                local r = api:get("/api/releases", query, timeout)
                return { ok = r.ok, status = r.status, error = r.error, need_login = r.need_login, data = r.data }
            end)
        if not completed then return end
        if not (res and res.ok and res.data) then
            self:showError(res, function() self:fetchReleases(state, expand) end)
            return
        end
        if not expand then
            state.releases = {}
            state.expanded = false
            state.format = nil
        end
        local seen = {}
        for _i, rel in ipairs(state.releases) do seen[rel.source_id or ""] = true end
        local added = 0
        for _i, rel in ipairs(res.data.releases or {}) do
            if not seen[rel.source_id or ""] then
                seen[rel.source_id or ""] = true
                state.releases[#state.releases + 1] = rel
                added = added + 1
            end
        end
        if expand then
            state.expanded = true
            notify(T(_("%1 more releases"), added))
        end
        local items = self:releaseItems(state)
        if state.shown then
            self:replace(items, 1, self:releaseSubtitle(state))
        else
            state.shown = true
            self:push(T(_("%1: %2"), src.display_name or src.name, book.title or ""), items, self:releaseSubtitle(state))
        end
    end)
end

function Shelfmark:findReleases(book, src)
    self:fetchReleases({ book = book, src = src, releases = {} }, false)
end

-- Releases that pass the hidden-format and language filters.
function Shelfmark:visibleReleases(state)
    local hidden_formats = hiddenFormats()
    local langs = selectedLanguages()
    local map = languageMap()
    local out, hidden = {}, 0
    for _i, rel in ipairs(state.releases) do
        local f = releaseFormat(rel)
        if (f and hidden_formats[f]) or not languageMatches(rel.language, langs, map) then
            hidden = hidden + 1
        else
            out[#out + 1] = rel
        end
    end
    return out, hidden
end

function Shelfmark:releaseSubtitle(state)
    local visible, hidden = self:visibleReleases(state)
    local n = 0
    for _i, rel in ipairs(visible) do
        if not state.format or (releaseFormat(rel) or "?") == state.format then n = n + 1 end
    end
    if hidden > 0 then
        return T(_("%1 releases · %2 hidden by filters"), n, hidden)
    end
    return T(_("%1 releases"), n)
end

-- Ask for the words to search this source with, like the web app's edit
-- button. Reset goes back to searching by the book's details.
function Shelfmark:editReleaseQuery(state)
    local default = util.trim((state.book.title or "") .. " " .. (joinAuthors(state.book) or ""))
    local dialog
    dialog = InputDialog:new{
        title = _("Search terms"),
        input = state.manual_query or default,
        description = T(_("Search %1 with these words instead of the book's details."),
            state.src.display_name or state.src.name),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Reset"), callback = function()
                UIManager:close(dialog)
                if state.manual_query then
                    state.manual_query = nil
                    self:fetchReleases(state, false)
                end
            end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = util.trim(dialog:getInputText() or "")
                if q == "" then return end
                UIManager:close(dialog)
                state.manual_query = q
                self:fetchReleases(state, false)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Shelfmark:releaseItems(state)
    local refresh = function() self:replace(self:releaseItems(state), 1, self:releaseSubtitle(state)) end
    local items = {
        {
            text = _("Search terms"),
            mandatory = state.manual_query or _("book details"),
            callback = function() self:editReleaseQuery(state) end,
        },
        {
            text = _("Languages"),
            mandatory = languagesLabel(),
            -- The languages are also sent to the server, so search again.
            callback = function() self:chooseLanguages(function() self:fetchReleases(state, false) end) end,
        },
        {
            text = _("Hidden formats"),
            mandatory = hiddenFormatsLabel(),
            callback = function() self:chooseFormats(refresh) end,
        },
    }
    local visible = self:visibleReleases(state)
    local counts, order = {}, {}
    for _i, rel in ipairs(visible) do
        local f = releaseFormat(rel) or "?"
        if not counts[f] then counts[f] = 0; order[#order + 1] = f end
        counts[f] = counts[f] + 1
    end
    if state.format and not counts[state.format] then state.format = nil end
    if #order > 1 then
        items[#items + 1] = {
            text = _("Show format"),
            mandatory = state.format and state.format:upper() or _("All"),
            callback = function()
                local opts = { { text = _("All"), callback = function()
                    state.format = nil
                    self:goBack()
                    refresh()
                end } }
                for _i, f in ipairs(order) do
                    opts[#opts + 1] = {
                        text = f:upper(),
                        mandatory = tostring(counts[f]),
                        callback = function()
                            state.format = f
                            self:goBack()
                            refresh()
                        end,
                    }
                end
                self:push(_("Show format"), opts)
            end,
        }
    end
    items[#items].separator = true
    local shown = 0
    for _i, rel in ipairs(visible) do
        if not state.format or (releaseFormat(rel) or "?") == state.format then
            local title = nonEmpty(rel.title) or state.book.title or _("Unknown title")
            local author = rel.extra and nonEmpty(rel.extra.author)
            items[#items + 1] = {
                text = author and (title .. " — " .. author) or title,
                mandatory = releaseDetails(rel),
                callback = function() self:confirmDownload(state, rel) end,
            }
            shown = shown + 1
        end
    end
    if shown == 0 then
        local text = #state.releases > 0
            and _("No releases match the language and format filters")
            or _("No releases found")
        items[#items + 1] = { text = text, select_enabled = false }
    end
    if not state.expanded then
        items[#items + 1] = {
            text = _("Expand search…"),
            callback = function() self:fetchReleases(state, true) end,
        }
    end
    return items
end

-- Same fields the web app sends to /api/releases/download.
local function downloadPayload(book, rel)
    local extra = rel.extra or {}
    local downloads = tonumber(extra.downloads) or 0
    return {
        source = rel.source,
        source_id = rel.source_id,
        title = book.title,
        author = joinAuthors(book),
        year = book.publish_year and tostring(book.publish_year) or nil,
        format = rel.format,
        size = rel.size,
        size_bytes = rel.size_bytes,
        downloads = downloads,
        download_url = rel.download_url,
        protocol = rel.protocol,
        indexer = rel.indexer,
        seeders = rel.seeders,
        extra = rel.extra,
        preview = book.cover_url,
        content_type = CONTENT_TYPE,
        series_name = book.series_name,
        series_position = book.series_position,
        subtitle = book.subtitle,
        language = rel.language,
    }
end

function Shelfmark:confirmDownload(state, rel)
    local book = state.book
    local s = settings()
    local text = T(_("Download this book?\n\n%1\n%2\n\nFrom: %3"),
        nonEmpty(rel.title) or book.title or "",
        releaseDetails(rel),
        state.src.display_name or state.src.name)
    if s.auto_save then
        text = text .. "\n\n" .. T(_("It will be saved to %1 when ready."), downloadDir())
    end
    UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = _("Download"),
        ok_callback = function()
            local api = self:api()
            local res = busy(_("Sending to Shelfmark…"), function()
                return api:post("/api/releases/download", downloadPayload(book, rel))
            end)
            if not res.ok then
                self:showError(res, function() self:confirmDownload(state, rel) end)
                return
            end
            if s.auto_save and rel.source_id then
                self:watch(rel.source_id, book.title)
            end
            notify(T(_("Queued: %1"), book.title or ""))
        end,
    })
end

-- ── Downloads ───────────────────────────────────────────────────────────────

-- Download a finished task's file to this device. `done(path)` on success.
function Shelfmark:saveTask(id, entry, done)
    local api = self:api()
    if not self:ensureAuthenticated(api, function() self:saveTask(id, entry, done) end) then
        return
    end
    local dir = downloadDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        util.makePath(dir)
    end
    local fallback = (entry.title or tostring(id)) .. (entry.format and ("." .. entry.format:lower()) or "")
    Trapper:wrap(function()
        local completed, res = runInBackground(T(_("Saving “%1”…\n\nTap to cancel."), entry.title or ""), function()
            return api:downloadFile(id, dir, fallback)
        end)
        if not completed then
            os.remove(dir .. "/.shelfmark-download.part")
            return
        end
        if not (res and res.ok) then
            self:showError(res, function() self:saveTask(id, entry, done) end)
            return
        end
        settings().saved[tostring(id)] = res.path
        saveSettings()
        local FileManager = require("apps/filemanager/filemanager")
        if FileManager.instance then FileManager.instance:onRefresh() end
        if done then done(res.path) end
        self:offerOpen(res.path, entry.title)
    end)
end

function Shelfmark:offerOpen(path, title)
    UIManager:show(ConfirmBox:new{
        text = T(_("Saved “%1” to\n%2\n\nOpen it now?"), title or "", path),
        ok_text = _("Open"),
        cancel_text = _("Later"),
        ok_callback = function()
            self:closeMenu()
            local ReaderUI = require("apps/reader/readerui")
            if ReaderUI.instance then
                ReaderUI.instance:switchDocument(path)
            else
                ReaderUI:showReader(path)
            end
        end,
    })
end

function Shelfmark:downloadItems(status)
    local saved = settings().saved
    local items = {
        { text = _("Refresh"), callback = function() self:showDownloads(true) end },
    }
    local unsaved = {}
    for _i, group in ipairs(STATUS_GROUPS) do
        local entries = {}
        for id, entry in pairs(status[group.key] or {}) do
            entry._id = entry.id or id
            entries[#entries + 1] = entry
        end
        table.sort(entries, function(a, b) return (a.added_time or 0) > (b.added_time or 0) end)
        for _i, entry in ipairs(entries) do
            local id = tostring(entry._id)
            local label = group.label
            if group.key == "downloading" and tonumber(entry.progress) then
                label = string.format("%s %d%%", label, math.floor(tonumber(entry.progress)))
            elseif group.key == "complete" and saved[id] then
                label = _("On this device")
            end
            local title = entry.title or _("Unknown title")
            if nonEmpty(entry.author) then title = title .. " — " .. entry.author end
            local item = { text = title, mandatory = label }
            if group.key == "complete" then
                if not saved[id] then unsaved[#unsaved + 1] = entry end
                item.callback = function()
                    if saved[id] and lfs.attributes(saved[id], "mode") == "file" then
                        self:offerOpen(saved[id], entry.title)
                    else
                        self:saveTask(id, entry, function() self:showDownloads(true) end)
                    end
                end
            elseif ACTIVE_GROUPS[group.key] then
                item.callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Cancel the download of “%1”?"), entry.title or ""),
                        ok_text = _("Cancel download"),
                        cancel_text = _("Keep"),
                        ok_callback = function()
                            local api = self:api()
                            local res = busy(_("Cancelling…"), function()
                                return api:delete("/api/download/" .. util.urlEncode(id) .. "/cancel")
                            end)
                            if not res.ok then self:showError(res) end
                            Shared.watching[id] = nil
                            self:showDownloads(true)
                        end,
                    })
                end
            elseif group.key == "error" then
                item.callback = function()
                    UIManager:show(InfoMessage:new{
                        text = T(_("%1\n\n%2"), entry.title or "", entry.status_message or _("Download failed")),
                    })
                end
            else
                item.select_enabled = false
            end
            items[#items + 1] = item
        end
    end
    if #unsaved > 1 then
        table.insert(items, 2, {
            text = T(_("Save all %1 finished books to this device"), #unsaved),
            callback = function()
                local function nextOne(i)
                    local entry = unsaved[i]
                    if not entry then self:showDownloads(true) return end
                    self:saveTask(tostring(entry._id), entry, function() nextOne(i + 1) end)
                end
                nextOne(1)
            end,
        })
    end
    if #items == 1 then
        items[#items + 1] = { text = _("No downloads"), select_enabled = false }
    end
    return items
end

function Shelfmark:showDownloads(refresh)
    local api = self:api()
    local res = busy(_("Loading downloads…"), function() return api:get("/api/status") end)
    if not (res.ok and res.data) then
        self:showError(res, function() self:showDownloads(refresh) end)
        return
    end
    local items = self:downloadItems(res.data)
    if refresh and self.current and self.current.is_downloads then
        self:replace(items)
    else
        self:push(_("Downloads"), items)
        self.current.is_downloads = true
    end
end

-- ── Save finished downloads automatically ───────────────────────────────────

function Shelfmark:watch(id, title)
    Shared.watching[tostring(id)] = { title = title, since = os.time() }
    self:schedulePoll()
end

function Shelfmark:schedulePoll()
    if Shared.poll_scheduled then return end
    Shared.poll_scheduled = true
    UIManager:scheduleIn(POLL_SECONDS, function()
        Shared.poll_scheduled = false
        self:poll()
    end)
end

function Shelfmark:poll()
    if next(Shared.watching) == nil then return end
    if not NetworkMgr:isOnline() then
        self:schedulePoll()
        return
    end
    local api = self:api()
    local res = api:get("/api/status", nil, 15)
    if not (res.ok and res.data) then
        if res.need_login then
            Shared.watching = {}
            notify(_("Shelfmark: log in again to save downloads"))
            return
        end
        self:schedulePoll()
        return
    end
    local now = os.time()
    -- Tasks are keyed by the release id we sent; fall back to the title in
    -- case a source gives the task a different id.
    local function find(id, title)
        local by_title
        for _i, group in ipairs(STATUS_GROUPS) do
            for key, entry in pairs(res.data[group.key] or {}) do
                if tostring(entry.id or key) == id then return group.key, entry end
                if title and entry.title == title then by_title = by_title or { group.key, entry } end
            end
        end
        if by_title then return by_title[1], by_title[2] end
    end
    for id, w in pairs(Shared.watching) do
        local state, entry = find(id, w.title)
        local task_id = entry and entry.id and tostring(entry.id) or id
        if state == "complete" then
            Shared.watching[id] = nil
            local dir = downloadDir()
            if lfs.attributes(dir, "mode") ~= "directory" then util.makePath(dir) end
            local fallback = (entry.title or task_id) .. (entry.format and ("." .. entry.format:lower()) or "")
            local saved = api:downloadFile(task_id, dir, fallback)
            if saved.ok then
                settings().saved[task_id] = saved.path
                saveSettings()
                local FileManager = require("apps/filemanager/filemanager")
                if FileManager.instance then FileManager.instance:onRefresh() end
                self:offerOpen(saved.path, entry.title or w.title)
            else
                notify(T(_("Shelfmark: could not save “%1”: %2"), w.title or "", saved.error or ""))
            end
        elseif state == "error" then
            Shared.watching[id] = nil
            notify(T(_("Shelfmark: “%1” failed: %2"), w.title or "", entry.status_message or ""))
        elseif state == "cancelled" then
            Shared.watching[id] = nil
        elseif now - w.since > WATCH_LIMIT_SECONDS then
            Shared.watching[id] = nil
        end
    end
    if next(Shared.watching) ~= nil then self:schedulePoll() end
end

-- ── Settings (KOReader main menu) ───────────────────────────────────────────

function Shelfmark:editServer(on_done)
    local s = settings()
    local dialog
    dialog = InputDialog:new{
        title = _("Shelfmark server address"),
        input = s.server_url or "https://",
        input_hint = "https://shelfmark.example.com",
        description = _("Use https:// for anything reachable from the internet."),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local value = util.trim(dialog:getInputText() or ""):gsub("/+$", "")
                if not value:match("^https?://[^/]+") then
                    UIManager:show(InfoMessage:new{ text = _("Enter an address starting with https://") })
                    return
                end
                UIManager:close(dialog)
                if value ~= s.server_url then
                    s.server_url = value
                    s.cookies = {}
                    Shared.info = nil
                    saveSettings()
                end
                if on_done then on_done() end
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Shelfmark:editProxyLogin()
    local s = settings()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Proxy login"),
        fields = {
            { description = _("Username"), text = s.basic_user or "", hint = _("Leave empty if not used") },
            { description = _("Password"), text = s.basic_pass or "", hint = _("Password"), text_type = "password" },
        },
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local f = dialog:getFields()
                s.basic_user = nonEmpty(f[1])
                s.basic_pass = s.basic_user and nonEmpty(f[2]) or nil
                saveSettings()
                UIManager:close(dialog)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Shelfmark:chooseDownloadDir(touchmenu, on_done)
    local PathChooser = require("ui/widget/pathchooser")
    UIManager:show(PathChooser:new{
        title = _("Save books to"),
        select_file = false,
        show_files = false,
        path = downloadDir(),
        onConfirm = function(path)
            settings().download_dir = path
            saveSettings()
            if touchmenu then touchmenu:updateItems() end
            if on_done then on_done() end
        end,
    })
end

function Shelfmark:addToMainMenu(menu_items)
    menu_items.shelfmark = {
        text = _("Shelfmark"),
        sorting_hint = "search",
        sub_item_table = {
            {
                text = _("Search Shelfmark"),
                callback = function(touchmenu)
                    if touchmenu then touchmenu:closeMenu() end
                    self:open()
                end,
            },
            {
                text = _("Downloads"),
                callback = function(touchmenu)
                    if touchmenu then touchmenu:closeMenu() end
                    self:open(function() self:showDownloads() end)
                end,
                separator = true,
            },
            {
                text_func = function()
                    return T(_("Server: %1"), settings().server_url or _("not set"))
                end,
                keep_menu_open = true,
                callback = function(touchmenu)
                    self:editServer(function() if touchmenu then touchmenu:updateItems() end end)
                end,
            },
            {
                text_func = function()
                    local s = settings()
                    if next(s.cookies) then
                        return T(_("Account: %1"), s.username or "?")
                    end
                    return _("Account: not logged in")
                end,
                keep_menu_open = true,
                callback = function(touchmenu)
                    local s = settings()
                    if next(s.cookies) then
                        UIManager:show(ConfirmBox:new{
                            text = _("Log out of Shelfmark on this device?"),
                            ok_text = _("Log out"),
                            ok_callback = function()
                                self:logout()
                                if touchmenu then touchmenu:updateItems() end
                            end,
                        })
                    else
                        if not self:api():isConfigured() then
                            self:editServer(function() if touchmenu then touchmenu:updateItems() end end)
                            return
                        end
                        self:showLogin(function() if touchmenu then touchmenu:updateItems() end end)
                    end
                end,
            },
            {
                text = _("Remember password on this device"),
                help_text = _("Lets the plugin log in again by itself when the session expires. The password is stored unencrypted in KOReader's settings file."),
                checked_func = function() return settings().remember_password == true end,
                callback = function()
                    local s = settings()
                    s.remember_password = not s.remember_password
                    if s.remember_password then
                        s.password = Shared.session_password
                    else
                        s.password = nil
                    end
                    saveSettings()
                end,
            },
            {
                text = _("Save finished downloads automatically"),
                checked_func = function() return settings().auto_save == true end,
                callback = function()
                    local s = settings()
                    s.auto_save = not s.auto_save
                    saveSettings()
                end,
            },
            {
                text_func = function() return T(_("Save books to: %1"), downloadDir()) end,
                keep_menu_open = true,
                callback = function(touchmenu) self:chooseDownloadDir(touchmenu) end,
            },
            {
                text = _("Proxy login (optional)"),
                help_text = _("HTTP Basic login for a reverse proxy in front of Shelfmark. Leave empty if your proxy doesn't ask for one."),
                keep_menu_open = true,
                callback = function() self:editProxyLogin() end,
            },
        },
    }
end

return Shelfmark
