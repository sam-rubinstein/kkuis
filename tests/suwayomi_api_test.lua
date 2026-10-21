-- kindle/plugins/manga.koplugin/suwayomi_api.lua against a stand-in HTTP
-- layer: downloading a chapter's CBZ from Suwayomi-Server
-- (GET /api/v1/chapter/<id>/download).

local here = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local PLUGIN = here .. "/../kindle/plugins/manga.koplugin/"

-- ── LuaSocket and friends, just enough for the client ───────────────────────

local server -- what the fake server answers: { status, headers, body }
local requests

local http = { TIMEOUT = 60 }
function http.request(reqt)
    requests[#requests + 1] = reqt
    if server.fail then return nil, server.fail end
    if reqt.sink then
        reqt.sink(server.body)
        reqt.sink(nil)
    end
    return 1, server.status, server.headers or {}
end

local ltn12 = { source = {}, sink = {} }
function ltn12.source.string(s) return function() local v = s; s = nil; return v end end
function ltn12.sink.table(t) return function(chunk) if chunk then t[#t + 1] = chunk end return 1 end end
function ltn12.sink.file(fh)
    return function(chunk)
        if chunk then fh:write(chunk) else fh:close() end
        return 1
    end
end

package.loaded["socket.http"] = http
package.loaded["ssl.https"] = { TIMEOUT = 60, tcp = function() return function() end end }
package.loaded["ltn12"] = ltn12
package.loaded["mime"] = { b64 = function(s) return "b64(" .. s .. ")" end }
package.loaded["socket"] = { try = function(...) return ... end }
package.loaded["socket.url"] = {
    parse = function(u)
        local scheme, host = u:match("^(%a+)://([^/:]+)")
        return { scheme = scheme, host = host }
    end,
}
-- Decodes only the one reply the GraphQL test sends.
package.loaded["rapidjson"] = {
    null = {},
    encode = function() return "{}" end,
    decode = function(s) return s == "graphql-reply" and { data = { answer = 42 } } or {} end,
}

local Api = dofile(PLUGIN .. "suwayomi_api.lua")

local tmpdir = os.tmpname()
os.remove(tmpdir)
assert(os.execute("mkdir " .. tmpdir))

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local s = fh:read("a")
    fh:close()
    return s
end

local function client()
    requests = {}
    return Api.new{ base_url = "http://suwayomi.local:4567/", username = "manga", password = "pw" }
end

-- ── Tests ───────────────────────────────────────────────────────────────────

local tests = {}

function tests.download_saves_the_chapter_and_reads_its_name()
    server = {
        status = 200,
        headers = { ["content-disposition"] = 'attachment; filename="Medalist - Ch. 53 - Score 53 [official].cbz"' },
        body = "PK-cbz-bytes",
    }
    local path = tmpdir .. "/one.part"
    local res = client():downloadChapter(132, path)
    assert(res.ok, tostring(res.error))
    assert(res.name == "Medalist - Ch. 53 - Score 53 [official].cbz", tostring(res.name))
    assert(readFile(path) == "PK-cbz-bytes", "file content: " .. tostring(readFile(path)))
    local req = requests[1]
    assert(req.url == "http://suwayomi.local:4567/api/v1/chapter/132/download", req.url)
    assert(req.method == "GET", tostring(req.method))
    assert(req.headers.Authorization == "Basic b64(manga:pw)", tostring(req.headers.Authorization))
end

function tests.failed_download_leaves_no_file()
    server = { status = 404, body = "Not found" }
    local path = tmpdir .. "/two.part"
    local res = client():downloadChapter(7, path)
    assert(not res.ok, "should fail")
    assert(res.error == "HTTP 404", tostring(res.error))
    assert(readFile(path) == nil, "partial file left behind")
end

function tests.download_asks_for_a_login_on_401()
    server = { status = 401, body = "" }
    local path = tmpdir .. "/three.part"
    local res = client():downloadChapter(7, path)
    assert(not res.ok and res.need_login, "should ask for a login")
    assert(readFile(path) == nil, "partial file left behind")
end

function tests.network_error_leaves_no_file()
    server = { fail = "timeout" }
    local path = tmpdir .. "/four.part"
    local res = client():downloadChapter(7, path)
    assert(not res.ok and res.error == "timeout", tostring(res.error))
    assert(readFile(path) == nil, "partial file left behind")
end

function tests.graphql_still_posts_with_the_login()
    server = { status = 200, body = "graphql-reply" }
    local res = client():gql("{ answer }")
    assert(res.ok and res.data.answer == 42, tostring(res.error))
    local req = requests[1]
    assert(req.url == "http://suwayomi.local:4567/api/graphql", req.url)
    assert(req.method == "POST", tostring(req.method))
    assert(req.headers.Authorization == "Basic b64(manga:pw)", tostring(req.headers.Authorization))
end

function tests.graphql_reports_http_errors()
    server = { status = 502, body = "Bad gateway" }
    local res = client():gql("{ answer }")
    assert(not res.ok and res.error == "HTTP 502", tostring(res.error))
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
os.execute("rm -rf " .. tmpdir)
print(string.format("suwayomi_api_test.lua: %d passed, %d failed", #names - failed, failed))
os.exit(failed == 0 and 0 or 1)
