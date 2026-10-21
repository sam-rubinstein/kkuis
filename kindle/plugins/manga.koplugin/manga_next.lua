--[[--
Finds the chapter after the one just read on the Suwayomi server, for "Read
next" at the end of a chapter (kindle/patches/2-manga-cleanup.lua).

The manga is the one the chapter was saved from (manga_saver.lua remembers
chapter id -> path); for files that came from elsewhere it is looked up by
the series name in the file's ComicInfo.xml, preferring a followed manga.
]]

local _ = require("gettext")
local T = require("ffi/util").template

local Q_CHAPTER = "query($id: Int!) { chapter(id: $id) { id mangaId } }"

local Q_BY_TITLE = [[query($title: String!) {
  mangas(filter: { title: { notDistinctFromInsensitive: $title } }) { nodes { id title inLibrary } } }]]

local Q_CHAPTERS = [[query($id: Int!) {
  manga(id: $id) { id title
    chapters { nodes { id name chapterNumber isDownloaded sourceOrder } } } }]]

local Next = {}

-- The chapter right after `number`: the lowest higher number; of several
-- copies of it (scanlators), one the server already has, then source order.
function Next.pick(chapters, number)
    local best
    for _i, c in ipairs(chapters) do
        local n = tonumber(c.chapterNumber)
        if n and n > number + 1e-9 then
            local bn = best and tonumber(best.chapterNumber)
            if not best or n < bn - 1e-9
                    or (math.abs(n - bn) <= 1e-9 and (
                        (c.isDownloaded and not best.isDownloaded)
                        or (c.isDownloaded == best.isDownloaded
                            and (tonumber(c.sourceOrder) or 0) < (tonumber(best.sourceOrder) or 0)))) then
                best = c
            end
        end
    end
    return best
end

-- Manga id for `file`: through the chapter it was saved from, else by title.
local function mangaId(api, saved, file, series)
    for id, path in pairs(saved or {}) do
        if path == file then
            local res = api:gql(Q_CHAPTER, { id = tonumber(id) })
            if not res.ok then return nil, res.error end
            local c = res.data and res.data.chapter
            if c and c.mangaId then return c.mangaId end
            break -- gone from the server: try the title
        end
    end
    local res = api:gql(Q_BY_TITLE, { title = series })
    if not res.ok then return nil, res.error end
    local nodes = res.data and res.data.mangas and res.data.mangas.nodes or {}
    for _i, m in ipairs(nodes) do
        if m.inLibrary then return m.id end
    end
    if nodes[1] then return nodes[1].id end
    return nil, T(_("Suwayomi has no manga called “%1”."), series)
end

--[[
The chapter after `number` of the manga that `file` (series `series`)
belongs to: { id, name, chapterNumber, isDownloaded, title = the manga's
title }, false when there is none yet, or nil, error.
]]
function Next.find(api, saved, file, series, number)
    local id, err = mangaId(api, saved, file, series)
    if not id then return nil, err end
    local res = api:gql(Q_CHAPTERS, { id = id })
    if not res.ok then return nil, res.error end
    local manga = res.data and res.data.manga
    if not manga then return nil, T(_("Suwayomi has no manga called “%1”."), series) end
    local best = Next.pick(manga.chapters and manga.chapters.nodes or {}, number)
    if not best then return false end
    best.title = manga.title
    return best
end

return Next
