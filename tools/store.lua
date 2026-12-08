-- The shared store: farming data players send in with /ff contribute, kept in store/ and
-- shipped with the addon as FarmForever/Store.lua, so a new player starts with it.
--
--   lua5.1 tools/store.lua add <who> <file> [<result>]
--       Takes in the code found in <file> (the text of a GitHub issue), sent by <who> (their
--       GitHub user id). Each entry goes through the addon's own checks, the ones messages
--       from other players get; what holds up is kept as store/<who>-<id>.txt. A line saying
--       what happened is written to <result>, for answering the issue with.
--   lua5.1 tools/store.lua build
--       Writes FarmForever/Store.lua from what's in store/, newest first, dropping what's
--       older than half a year.
--
-- Run from the repository root. The Store workflow (.github/workflows/store.yml) does both.
--
-- What a player sends has no character name in it: a code is "FarmForever1:c-<id>:<entries>",
-- where <id> is a random id their copy of the addon made up. It's kept with who sent it so a
-- player's newer code replaces their older one, and nobody can replace someone else's.

local M = {}
M.DIR = "store"
M.OUT = "FarmForever/Store.lua"
M.DAYS = 180          -- how long what a player sent in is kept
M.MAX_LINES = 1500    -- entries taken from one code
M.MAX_PER_USER = 12   -- codes kept for one sender (one for each character, say)
M.MAX_BYTES = 1500000 -- how big Store.lua may get; the oldest are left out past this

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local function write(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
end

-- The list of what's in the store (store/index.txt): Lua can't list a folder by itself.
local function index()
    local names = {}
    for name in (read(M.DIR .. "/index.txt") or ""):gmatch("[^\r\n]+") do
        if name:match("^%d+%-%x+%.txt$") then names[#names + 1] = name end
    end
    return names
end

local function saveIndex(names)
    table.sort(names)
    write(M.DIR .. "/index.txt", table.concat(names, "\n") .. (#names > 0 and "\n" or ""))
end

-- entry reads one player's file: when it was sent, and its entries.
local function entry(name)
    local text = read(M.DIR .. "/" .. name)
    if not text then return nil end
    local t, lines = nil, {}
    for line in text:gmatch("[^\r\n]+") do
        if not t then t = tonumber(line:match("^t=(%d+)$")) or 0 else lines[#lines + 1] = line end
    end
    return { name = name, id = name:match("^%d+%-(%x+)%.txt$"), t = t or 0, lines = lines }
end

-- extract finds the code in what was sent: its id and its entries.
function M.extract(text)
    local id, body = (text or ""):match("FarmForever1:c%-(%x+):([^\r\n`]*)")
    if not id or #id < 8 or #id > 32 then return nil end
    return id:lower(), body
end

-- check puts a code's entries through the addon's checks and returns the ones that hold up,
-- and how many there were. ns is the addon, loaded in the stand-in game the tests use.
function M.check(ns, body)
    local kept, seen = {}, 0
    for part in body:gmatch("[^;]+") do
        seen = seen + 1
        local line = part:gsub("%^", "|")
        local kind = line:sub(1, 2)
        -- No control characters, nothing longer than the game sends, no prices or hellos.
        if #kept < M.MAX_LINES and #line <= 255 and not line:find("%c") and kind ~= "P|" and kind ~= "H|"
            and ns.share.decode("store-check", line) then
            kept[#kept + 1] = line
        end
    end
    return kept, seen
end

-- add takes in what <who> sent at time now. Returns whether anything was kept, and a line
-- saying what happened (made only of this tool's own words and numbers).
function M.add(ns, who, text, now)
    who = tostring(who or "")
    if not who:match("^%d+$") or #who > 20 then return false, "Couldn't tell who sent this." end
    local id, body = M.extract(text)
    if not id then
        return false, "No FarmForever store code was found. In the game, type `/ff contribute`, copy the whole code and paste it here."
    end
    local kept, seen = M.check(ns, body)
    if #kept == 0 then
        return false, ("None of the %d entries in that code could be used. Make sure the whole code was pasted, from a current version of the addon."):format(seen)
    end
    local name = who .. "-" .. id .. ".txt"
    write(M.DIR .. "/" .. name, "t=" .. now .. "\n" .. table.concat(kept, "\n") .. "\n")
    -- Listed once; and one sender keeps only so many codes, the newest.
    local names, mine, listed = index(), {}, false
    for _, n in ipairs(names) do
        if n == name then listed = true end
    end
    if not listed then names[#names + 1] = name end
    for _, n in ipairs(names) do
        if n:match("^(%d+)%-") == who then
            local e = entry(n)
            mine[#mine + 1] = { name = n, t = e and e.t or 0 }
        end
    end
    table.sort(mine, function(a, b) return a.t > b.t end)
    local gone = {}
    for i = M.MAX_PER_USER + 1, #mine do
        gone[mine[i].name] = true
        os.remove(M.DIR .. "/" .. mine[i].name)
    end
    local left = {}
    for _, n in ipairs(names) do
        if not gone[n] then left[#left + 1] = n end
    end
    saveIndex(left)
    return true, ("Thanks! %d of %d entries were taken into the store. They'll come with the addon from its next release."):format(#kept, seen)
end

-- build writes the addon's copy of the store. Returns how many players are in it and its size.
function M.build(now)
    local names, list, left = index(), {}, {}
    for _, name in ipairs(names) do
        local e = entry(name)
        if e and e.id and #e.lines > 0 and e.t > now - M.DAYS * 86400 then
            list[#list + 1], left[#left + 1] = e, name
        else
            os.remove(M.DIR .. "/" .. name)
        end
    end
    saveIndex(left)
    table.sort(list, function(a, b)
        if a.t ~= b.t then return a.t > b.t end
        return a.name < b.name
    end)
    local parts, size, players, newest = {}, 0, 0, 0
    for _, e in ipairs(list) do
        local rows = {}
        for _, line in ipairs(e.lines) do rows[#rows + 1] = ("%q"):format(line) end
        local chunk = ("{ %q, %d, {\n%s,\n} },\n"):format(e.id, e.t, table.concat(rows, ",\n"))
        if size + #chunk > M.MAX_BYTES then break end
        parts[#parts + 1], size, players = chunk, size + #chunk, players + 1
        newest = math.max(newest, e.t)
    end
    -- The version changes whenever what's in it does, and only then.
    local text = "-- The shared store: farming data players sent in with /ff contribute, put together by\n"
        .. "-- tools/store.lua. Don't edit: it's written again each time someone sends theirs.\n"
        .. "local _, ns = ...\n"
        .. ("ns.store = { version = %q, players = {\n"):format(newest .. ":" .. players .. ":" .. size)
        .. table.concat(parts) .. "} }\n"
    write(M.OUT, text)
    return players, #text
end

local function main(a)
    package.path = "tests/?.lua;" .. package.path
    if a[1] == "add" and a[2] and a[3] then
        FarmForeverDB, StaticPopupDialogs = nil, {}
        local W = require("wow")
        W.warrior()
        local ns = W.load("FarmForever")
        ns.store = nil -- what's already in the store doesn't bear on whether this holds up
        local ok, said = M.add(ns, a[2], read(a[3]) or "", os.time())
        if a[4] then write(a[4], said .. "\n") end
        print(said)
        os.exit(ok and 0 or 1)
    elseif a[1] == "build" then
        local players, size = M.build(os.time())
        print(("Store.lua: %d players, %d bytes"):format(players, size))
    else
        print("usage: lua5.1 tools/store.lua add <who> <file> [<result>] | build")
        os.exit(2)
    end
end

if arg and arg[0] and arg[0]:match("store%.lua$") then main(arg) end
return M
