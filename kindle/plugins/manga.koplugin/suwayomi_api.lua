--[[--
Small client for the Suwayomi-Server GraphQL API (/api/graphql).

TLS: KOReader's LuaSec defaults to verify = "none" and ships no CA bundle, so
HTTPS requests made the usual way accept any certificate. This client
verifies the server against Mozilla's root certificates (KOReader's own
data/ca-bundle.crt, or the copy bundled next to it in roots.pem) and checks
that the certificate is for the server's host name, which LuaSec does not do
by itself. (Same approach as shelfmark.koplugin.)

Auth: HTTP Basic (Suwayomi's AUTH_MODE=basic_auth).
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
  base_url  "https://suwayomi.example.com" (no trailing slash needed)
  cafile    path to PEM roots (required for https)
  username, password  HTTP Basic login
]]
function Api.new(opts)
    local self = setmetatable({}, Api)
    self.base_url = (opts.base_url or ""):gsub("/+$", "")
    self.cafile = opts.cafile
    self.username = opts.username
    self.password = opts.password
    local parsed = url.parse(self.base_url) or {}
    self.scheme = parsed.scheme
    self.host = parsed.host
    return self
end

function Api:isConfigured()
    return (self.scheme == "https" or self.scheme == "http") and self.host ~= nil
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

-- Send `reqt` (url relative to the server) with the login and TLS checks.
-- Returns { ok = bool, status, headers, error, need_login = true on 401 };
-- ok means a 2xx answer.
function Api:send(reqt, timeout)
    if not self:isConfigured() then
        return { ok = false, error = "Server address is not set" }
    end
    reqt.url = self.base_url .. reqt.url
    reqt.headers = reqt.headers or {}
    reqt.redirect = false
    if self.username and self.username ~= "" then
        reqt.headers["Authorization"] = "Basic " .. mime.b64(self.username .. ":" .. (self.password or ""))
    end
    if self.scheme == "https" then
        if not self.cafile then
            return { ok = false, error = "Missing certificate bundle" }
        end
        reqt.create = secureCreate(self.host, self.cafile)
    end

    setTimeouts(timeout or 30, -1)
    local ok, res, status, headers = pcall(http.request, reqt)
    resetTimeouts()

    if not ok then return { ok = false, error = tostring(res) } end
    if not res then return { ok = false, error = tostring(status) } end
    status = tonumber(status)
    if status == 401 then
        return { ok = false, status = status, need_login = true, error = "Login required" }
    end
    if not (status and status >= 200 and status < 300) then
        return { ok = false, status = status, error = "HTTP " .. tostring(status) }
    end
    return { ok = true, status = status, headers = headers }
end

-- File name from a Content-Disposition header, or nil.
local function filenameFromHeaders(headers)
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

--[[
Save a downloaded chapter's CBZ (the server zips it on request) to `path`.
Returns { ok = bool, name = the server's file name|nil, error, need_login }.
Nothing is left at `path` when it fails.
]]
function Api:downloadChapter(chapter_id, path)
    os.remove(path)
    local fh, err = io.open(path, "wb")
    if not fh then return { ok = false, error = "Cannot write " .. path .. ": " .. tostring(err) } end
    local res = self:send({
        url = "/api/v1/chapter/" .. tostring(chapter_id) .. "/download",
        method = "GET",
        sink = ltn12.sink.file(fh),
    }, 60)
    if io.type(fh) == "file" then fh:close() end -- the sink closes it when the body ends
    if not res.ok then
        os.remove(path)
        return { ok = false, error = res.error, need_login = res.need_login }
    end
    return { ok = true, name = filenameFromHeaders(res.headers) }
end

--[[
Run a GraphQL query or mutation. Returns
  { ok = bool, status = number|nil, data = the response's "data"|nil,
    error = string|nil, need_login = true on 401 }
`timeout`: seconds of silence allowed (default 30). Searches and chapter
lists go out to the manga site (and Cloudflare solving), so callers give
those more.
]]
function Api:gql(query, variables, timeout)
    local payload = rapidjson.encode({ query = query, variables = variables or {} })
    local body_parts = {}
    local res = self:send({
        url = "/api/graphql",
        method = "POST",
        headers = {
            ["Accept"] = "application/json",
            ["Content-Type"] = "application/json",
            ["Content-Length"] = tostring(#payload),
        },
        source = ltn12.source.string(payload),
        sink = ltn12.sink.table(body_parts),
    }, timeout)
    if not res.ok then return res end
    local status = res.status
    local decoded = Api.decode(table.concat(body_parts))
    if not decoded then
        return { ok = false, status = status, error = "Unexpected reply from the server" }
    end
    if type(decoded.errors) == "table" and decoded.errors[1] then
        -- Source errors come back as GraphQL errors with a long stack trace.
        local msg = tostring(decoded.errors[1].message or "error")
        msg = msg:gsub("\r", ""):match("^[^\n]*") or msg
        msg = msg:gsub("^Exception while fetching data %b(): ", "")
        return { ok = false, status = status, error = msg, data = decoded.data }
    end
    return { ok = true, status = status, data = decoded.data }
end

return Api
