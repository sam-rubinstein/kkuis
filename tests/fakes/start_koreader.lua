-- What KOReader's start does to a Kindle, as far as the installer cares: runs
-- kindle/patches/1-kui-unpack.lua from the Kindle's own patches folder.
-- Usage: lua tests/fakes/start_koreader.lua KINDLE_TOP_FOLDER
local here = arg[0]:match("^(.*)/[^/]+$") or "."
local top = assert(arg[1], "usage: start_koreader.lua KINDLE_TOP_FOLDER")
local env = dofile(here .. "/koreader_env.lua")(top .. "/koreader")
dofile(top .. "/koreader/patches/1-kui-unpack.lua")
for _, line in ipairs(env.log) do print(line) end
