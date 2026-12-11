-- apply_settings.lua: merge a recipe into a KOReader LuaSettings file.
--
-- Usage: lua55 apply_settings.lua <settings_file> <recipe_file> [--dry-run] [--merge]
--   --merge  ignore the recipe's `replace`, keeping keys the plugin wrote itself
--            (use when re-applying an updated recipe to a device already set up)
--
-- A recipe is a Lua file returning a table with any of:
--   replace = true  -- start from an empty table instead of the existing file
--   keep    = { "key", ... }  -- with replace: keys copied over from the old file
--   set     = { key = value, ... }  -- top-level keys, nested tables replaced whole
--   merge   = { key = { ... } }     -- deep-merged into existing nested tables
--   del     = { "key", ... }        -- top-level keys removed
-- The recipe can read the file's current contents as `current` (a copy), e.g.
-- to keep values entered on the device inside a list it rebuilds, and
-- `login(name)`: the installer's KUI_<name> environment variable, or nil when
-- empty or unset (logins typed into the installer, never stored on the PC).
-- `ui_font`: "fsme" with the FS Me option, otherwise "inclusivesans".
--
-- KOReader must not be running: it rewrites these files from memory on exit.

local target, recipe_path = arg[1], arg[2]
if not target or not recipe_path then
    io.stderr:write("usage: apply_settings.lua <settings_file> <recipe_file> [--dry-run] [--merge]\n")
    os.exit(2)
end
local dry_run, merge_only = false, false
for i = 3, #arg do
    if arg[i] == "--dry-run" then dry_run = true
    elseif arg[i] == "--merge" then merge_only = true
    else io.stderr:write("unknown option " .. arg[i] .. "\n"); os.exit(2) end
end

-- Runs on Lua 5.3+ on a computer and on Lua 5.1 or LuaJIT on the Kindle itself
-- (the Kindle's /usr/bin/lua, KOReader's luajit), so nothing below may depend
-- on 5.2+ features without a fallback.
local READ_ALL = _VERSION == "Lua 5.1" and "*a" or "a"

-- load() with an environment and text only (no precompiled chunks): Lua 5.2+
-- take both as arguments, Lua 5.1 and LuaJIT need loadstring and setfenv.
local function load_text(src, name, env)
    if not setfenv then return load(src, name, "t", env) end
    if src:byte(1) == 27 then return nil, name .. ": precompiled chunks are not accepted" end
    local chunk, err = loadstring(src, name)
    if chunk then setfenv(chunk, env) end
    return chunk, err
end

local function load_table(path, must_exist, env)
    local f = io.open(path, "rb")
    if not f then
        if must_exist then error("cannot open " .. path) end
        return {}
    end
    local src = f:read(READ_ALL)
    f:close()
    src = src:gsub("^\239\187\191", "") -- UTF-8 BOM (Notepad, PowerShell 5.1)
    local chunk, err = load_text(src, "@" .. path, env or {})
    if not chunk then error(err) end
    local ok, t = pcall(chunk)
    if not ok or type(t) ~= "table" then error("bad settings table in " .. path) end
    return t
end

local function deep_copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = deep_copy(x) end
    return t
end

local function deep_merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" and #v == 0 then
            deep_merge(dst[k], v)
        else
            dst[k] = deep_copy(v)
        end
    end
end

-- Serializer matching KOReader's dump() layout: sorted keys, 4-space indent.
local function key_less(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta == "number" end
    return a < b
end

local function fmt_value(v)
    local t = type(v)
    if t == "string" then return string.format("%q", v) end
    if t == "number" then
        -- Whole numbers without a decimal point, whatever the Lua: 3.0 and 3
        -- (Lua 5.3+ keeps the difference, Lua 5.1 has no integers) both
        -- become 3, as KOReader writes them. 0 also covers -0.0.
        if v == 0 then return "0" end
        if v == math.floor(v) and math.abs(v) < 2^53 then
            return string.format("%.0f", v)
        end
        return tostring(v)
    end
    if t == "boolean" then return tostring(v) end
    error("cannot serialize " .. t)
end

local function dump(v, indent, out)
    if type(v) ~= "table" then
        out[#out + 1] = fmt_value(v)
        return
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, key_less)
    out[#out + 1] = "{\n"
    local pad = string.rep("    ", indent + 1)
    for _, k in ipairs(keys) do
        local ks = type(k) == "number" and ("[" .. k .. "]") or ("[" .. string.format("%q", k) .. "]")
        out[#out + 1] = pad .. ks .. " = "
        dump(v[k], indent + 1, out)
        out[#out + 1] = ",\n"
    end
    out[#out + 1] = string.rep("    ", indent) .. "}"
end

local old = load_table(target, false)
local recipe = load_table(recipe_path, true, {
    pairs = pairs, ipairs = ipairs, string = string, table = table, math = math,
    type = type, tostring = tostring,
    current = deep_copy(old),
    ui_font = os.getenv("KUI_UI_FONT") or "inclusivesans",
    login = function(name)
        local v = os.getenv("KUI_" .. name)
        if v and v ~= "" then return v end
    end,
})

local new
if recipe.replace and not merge_only then
    new = {}
    for _, k in ipairs(recipe.keep or {}) do
        if old[k] ~= nil then new[k] = deep_copy(old[k]) end
    end
else
    new = deep_copy(old)
end
for _, k in ipairs(recipe.del or {}) do new[k] = nil end
for k, v in pairs(recipe.set or {}) do new[k] = deep_copy(v) end
for k, v in pairs(recipe.merge or {}) do
    if type(new[k]) ~= "table" then new[k] = {} end
    deep_merge(new[k], v)
end

-- Report top-level changes.
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local names = {}
for k in pairs(old) do names[k] = true end
for k in pairs(new) do names[k] = true end
local sorted = {}
for k in pairs(names) do sorted[#sorted + 1] = k end
table.sort(sorted, key_less)
local added, changed, removed = 0, 0, 0
for _, k in ipairs(sorted) do
    if old[k] == nil then added = added + 1; print("  + " .. tostring(k))
    elseif new[k] == nil then removed = removed + 1; print("  - " .. tostring(k))
    elseif not same(old[k], new[k]) then changed = changed + 1; print("  ~ " .. tostring(k)) end
end
print(string.format("%s: %d added, %d changed, %d removed", target, added, changed, removed))

if dry_run then return end

local out = { "-- " .. target:match("[^/\\]+$") .. "\nreturn " }
dump(new, 0, out)
out[#out + 1] = "\n"
local text = table.concat(out)
assert(load_text(text, "=check", {}), "serializer produced invalid Lua")
local f = assert(io.open(target, "wb"))
f:write(text)
f:close()
