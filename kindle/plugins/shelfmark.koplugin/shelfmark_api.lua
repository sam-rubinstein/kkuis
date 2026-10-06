--[[--
Small client for the Shelfmark web API.

TLS: KOReader's LuaSec defaults to verify = "none" and ships no CA bundle, so
HTTPS requests made the usual way accept any certificate. This client
verifies the server against Mozilla's root certificates (KOReader's own
data/ca-bundle.crt, or the copy bundled next to it in shelfmark_roots.pem)
and checks that the certificate is for the server's host name, which LuaSec
does not do by itself. Only roots are trusted, never one CA: behind
Cloudflare the issuer changes between networks and renewals.

Auth: Shelfmark's session cookie, from /api/auth/login (local account).
]]

local http   = require("socket.http")
local https  = require("ssl.https")
local ltn12  = require("ltn12")
local mime   = require("mime")
local socket = require("socket")
local url    = require("socket.url")
local rapidjson = require("rapidjson")

local Api = {}
Api.__index = Api

-- Cookie attributes that can look like "name=value" pairs in Set-Cookie.
local COOKIE_ATTRS = {
    expires = true, ["max-age"] = true, path = true, domain = true,
    samesite = true, secure = true, httponly = true, partitioned = true,
}

-- ── JSON ────────────────────────────────────────────────────────────────────

-- rapidjson decodes JSON null to a sentinel that is truthy in Lua.
-- Remove those so missing and null look the same to callers.
local function stripNulls(t)
    for k, v in pairs(t) do
        if v == rapidjson.null then
            t[k] = nil
        elseif type(v) == "table" then
            stripNulls(v)
        end
    end
    return t
end

function Api.decode(body)
    if not body or body == "" then return nil end
    local ok, data = pcall(rapidjson.decode, body)
    if not ok or type(data) ~= "table" then return nil end
    return stripNulls(data)
end

function Api.encode(t)
    return rapidjson.encode(t)
end

-- ── TLS ─────────────────────────────────────────────────────────────────────

local function hostMatches(pattern, host)
    pattern, host = pattern:lower(), host:lower()
    if pattern == host then return true end
    -- "*.example.com" matches exactly one label
    local suffix = pattern:match("^%*(%..+)$")
    if suffix then
        local rest = host:match("^[^.]+(%..+)$")
        return rest == suffix
    end
    return false
end

function Api.certMatchesHost(cert, host)
    local ok, exts = pcall(cert.extensions, cert)
    local san = ok and type(exts) == "table" and exts["2.5.29.17"]
    if san and type(san.dNSName) == "table" then
        for _, name in ipairs(san.dNSName) do
            if hostMatches(name, host) then return true end
        end
        return false
    end
    -- No subjectAltName: fall back to the subject's common name.
    local ok2, subject = pcall(cert.subject, cert)
    if ok2 and type(subject) == "table" then
        for _, entry in ipairs(subject) do
            if entry.name == "CN" or entry.oid == "2.5.4.3" then
                if hostMatches(entry.value, host) then return true end
            end
        end
    end
    return false
end

-- LuaSocket 'create' function: LuaSec connection that verifies the chain
-- against `cafile` and the certificate against `host`.
local function secureCreate(host, cafile)
    local params = {
        mode = "client",
        protocol = "any",
        options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" },
        verify = "peer",
        cafile = cafile,
    }
    local make = https.tcp(params)
    return function()
        local conn = make()
        local base_connect = conn.connect
        conn.connect = function(self, h, p)
            base_connect(self, h, p) -- chain check happens in the handshake
            local cert = self.sock.getpeercertificate and self.sock:getpeercertificate()
            if not (cert and Api.certMatchesHost(cert, host)) then
                pcall(self.sock.close, self.sock)
                socket.try(nil, "TLS certificate is not valid for " .. host)
            end
            return 1
        end
        return conn
    end
end

-- KOReader ships Mozilla's roots as data/ca-bundle.crt (relative to its
-- install dir, the working directory) and refreshes them every release.
-- Use that when present, else `fallback` (the plugin's own copy).
Api.KOREADER_CA_BUNDLE = "data/ca-bundle.crt"

function Api.pickCafile(fallback)
    local fh = io.open(Api.KOREADER_CA_BUNDLE, "rb")
    if fh then
        local size = fh:seek("end")
        fh:close()
        if size and size > 0 then return Api.KOREADER_CA_BUNDLE end
    end
    return fallback
end

-- ── Client ──────────────────────────────────────────────────────────────────

--[[
opts:
  base_url   "https://shelfmark.example.com" (no trailing slash needed)
  cafile     path to PEM roots (required for https)
  cookies    table name -> value (kept up to date in place)
  on_cookies function(cookies) called when the server changes them
  username, password  used to log in again when the session has expired
  basic_user, basic_pass  optional HTTP Basic auth for a proxy in front
]]
function Api.new(opts)
    local self = setmetatable({}, Api)
    self.base_url = (opts.base_url or ""):gsub("/+$", "")
    self.cafile = opts.cafile
    self.cookies = opts.cookies or {}
    self.on_cookies = opts.on_cookies
    self.username = opts.username
    self.password = opts.password
    self.basic_user = opts.basic_user
    self.basic_pass = opts.basic_pass
    local parsed = url.parse(self.base_url) or {}
    self.scheme = parsed.scheme
    self.host = parsed.host
    return self
end

function Api:isConfigured()
    return (self.scheme == "https" or self.scheme == "http") and self.host ~= nil
end

function Api:hasSession()
    return next(self.cookies) ~= nil
end

local function buildQuery(query)
    if not query then return "" end
    local keys = {}
    for k in pairs(query) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
        local v = query[k]
        if v ~= nil and v ~= "" and v ~= false then
            parts[#parts + 1] = url.escape(k) .. "=" .. url.escape(tostring(v))
        end
    end
    if #parts == 0 then return "" end
    return "?" .. table.concat(parts, "&")
end

function Api:_cookieHeader()
    local parts = {}
    for name, value in pairs(self.cookies) do
        parts[#parts + 1] = name .. "=" .. value
    end
    if #parts == 0 then return nil end
    table.sort(parts)
    return table.concat(parts, "; ")
end

function Api:_storeCookies(headers)
    local raw = headers and headers["set-cookie"]
    if not raw then return end
    local changed = false
    -- LuaSocket joins repeated headers with ", ". Expires dates contain
    -- ", " too, but are never followed by "name=" so they don't match.
    for name, value in (", " .. raw):gmatch(",%s*([^=;,%s]+)=([^;,]*)") do
        if not COOKIE_ATTRS[name:lower()] then
            if value == "" or value == '""' then
                if self.cookies[name] then self.cookies[name] = nil; changed = true end
            elseif self.cookies[name] ~= value then
                self.cookies[name] = value
                changed = true
            end
        end
    end
    if changed and self.on_cookies then self.on_cookies(self.cookies) end
end

local function setTimeouts(block, total)
    local ok, socketutil = pcall(require, "socketutil")
    if ok and socketutil then
        socketutil:set_timeout(block, total)
    end
    http.TIMEOUT = block
    https.TIMEOUT = block
end

local function resetTimeouts()
    local ok, socketutil = pcall(require, "socketutil")
    if ok and socketutil then
        socketutil:reset_timeout()
    else
        http.TIMEOUT = 60
        https.TIMEOUT = 60
    end
end

--[[
Low level request. Returns a result table:
  { ok = bool, status = number|nil, data = decoded JSON|nil,
    body = string|nil, headers = table|nil, error = string|nil }
opts: query, json (body table), sink (ltn12 sink, body not kept),
      timeout (seconds of silence allowed, default 30)
]]
function Api:raw(method, path, opts)
    opts = opts or {}
    if not self:isConfigured() then
        return { ok = false, error = "Server address is not set" }
    end
    local target = self.base_url .. path .. buildQuery(opts.query)
    local body_parts = {}
    local headers = {
        ["Accept"] = "application/json",
    }
    local cookie = self:_cookieHeader()
    if cookie then headers["Cookie"] = cookie end
    if self.basic_user and self.basic_user ~= "" then
        headers["Authorization"] = "Basic " ..
            (mime.b64(self.basic_user .. ":" .. (self.basic_pass or "")))
    end
    local source
    if opts.json then
        local payload = Api.encode(opts.json)
        source = ltn12.source.string(payload)
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#payload)
    elseif method ~= "GET" and method ~= "HEAD" then
        headers["Content-Length"] = "0"
    end
    local reqt = {
        url = target,
        method = method,
        headers = headers,
        source = source,
        sink = opts.sink or ltn12.sink.table(body_parts),
        redirect = false,
    }
    if self.scheme == "https" then
        if not self.cafile then
            return { ok = false, error = "Missing certificate bundle" }
        end
        reqt.create = secureCreate(self.host, self.cafile)
    end

    local timeout = opts.timeout or 30
    setTimeouts(timeout, -1)
    local ok, res, status, resp_headers = pcall(http.request, reqt)
    resetTimeouts()

    if not ok then
        return { ok = false, error = tostring(res) }
    end
    if not res then
        return { ok = false, error = tostring(status) }
    end
    status = tonumber(status)
    self:_storeCookies(resp_headers)
    local result = { status = status, headers = resp_headers }
    if not opts.sink then
        result.body = table.concat(body_parts)
        result.data = Api.decode(result.body)
    end
    result.ok = status ~= nil and status >= 200 and status < 300
    if not result.ok then
        local msg = result.data and (result.data.error or result.data.message)
        result.error = msg or ("HTTP " .. tostring(status))
    end
    return result
end

function Api:login(username, password)
    username = username or self.username
    password = password or self.password
    if not username or username == "" or not password or password == "" then
        return { ok = false, status = 401, error = "Log in required", need_login = true }
    end
    local res = self:raw("POST", "/api/auth/login", {
        json = { username = username, password = password, remember_me = true },
    })
    if res.ok and res.data and res.data.success == false then
        res.ok = false
        res.error = res.data.error or "Login failed"
    end
    return res
end

function Api:logout()
    local res = self:raw("POST", "/api/auth/logout")
    self.cookies = {}
    if self.on_cookies then self.on_cookies(self.cookies) end
    return res
end

-- Request that logs in again (if a password is known) when the session
-- has expired, then retries once.
function Api:call(method, path, opts)
    local res = self:raw(method, path, opts)
    if res.status == 401 then
        local login = self:login()
        if not login.ok then
            login.need_login = true
            return login
        end
        res = self:raw(method, path, opts)
    end
    if res.status == 401 then res.need_login = true end
    return res
end

function Api:get(path, query, timeout)
    return self:call("GET", path, { query = query, timeout = timeout })
end

function Api:post(path, body, timeout)
    return self:call("POST", path, { json = body or {}, timeout = timeout })
end

function Api:delete(path)
    return self:call("DELETE", path, {})
end

-- Download a finished file from the server into `dir`. Returns
-- { ok = true, path = ... } or { ok = false, error = ... }.
function Api:downloadFile(task_id, dir, fallback_name)
    local tmp = dir .. "/.shelfmark-download.part"
    os.remove(tmp)
    local fh, err = io.open(tmp, "wb")
    if not fh then return { ok = false, error = "Cannot write to " .. dir .. ": " .. tostring(err) } end
    local res = self:call("GET", "/api/localdownload", {
        query = { id = task_id },
        sink = ltn12.sink.file(fh),
        timeout = 60,
    })
    if not res.ok then
        os.remove(tmp)
        return { ok = false, error = res.error, need_login = res.need_login }
    end
    local name = Api.filenameFromHeaders(res.headers) or fallback_name or tostring(task_id)
    local util_ok, util = pcall(require, "util")
    if util_ok and util.getSafeFilename then
        name = util.getSafeFilename(name, dir)
    else
        name = name:gsub('[/\\:*?"<>|]', "_")
    end
    local base, ext = name:match("^(.*)(%.[^.]+)$")
    if not base then base, ext = name, "" end
    local path = dir .. "/" .. name
    local n = 2
    local existing = io.open(path, "rb")
    while existing do
        existing:close()
        path = string.format("%s/%s (%d)%s", dir, base, n, ext)
        n = n + 1
        existing = io.open(path, "rb")
    end
    local ok, rename_err = os.rename(tmp, path)
    if not ok then
        os.remove(tmp)
        return { ok = false, error = tostring(rename_err) }
    end
    return { ok = true, path = path }
end

function Api.filenameFromHeaders(headers)
    local cd = headers and headers["content-disposition"]
    if not cd then return nil end
    local star = cd:match("filename%*%s*=%s*[^']*'[^']*'([^;]+)")
    if star then
        return (star:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
    end
    local quoted = cd:match('filename%s*=%s*"([^"]+)"')
    if quoted then return quoted end
    return cd:match("filename%s*=%s*([^;]+)")
end

return Api
