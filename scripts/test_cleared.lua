-- 建築「去過／翻過／已清空」客戶端：資料格式、帳號檔、去過判定、容器掃描（預算、排除、整棟載入）、翻過（選著滿 1 秒）、
-- 自動門檻、再走進去比對（B1）、單機 B2、補貨（B4）、手動標記、提示與圖標代碼、其他房子（民宅檔、上限、不上傳）、格子索引。
-- 用真的 ClearedCodec、RoadCodec（記憶體假檔案系統）。
-- 用法：lua scripts/test_cleared.lua
local LUA = "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/"

local assertions, failures = 0, 0
local function check(value, label)
    assertions = assertions + 1
    if not value then failures = failures + 1; print("FAIL " .. label) end
end
local function eq(a, b, label) check(a == b, label .. " (got " .. tostring(a) .. ", want " .. tostring(b) .. ")") end

-- 假 Java ------------------------------------------------------------------------------
local function jlist(t)
    return { size = function() return #t end, get = function(_, i) return t[i + 1] end }
end
local files, unreadable = {}, {}
function cacheFileExists(path) return files[path] ~= nil end
function getMyDocumentFolder() return "test-cache" end
function fileExists(path) return files[path:match("^test%-cache/mod_storage/minidoracatminimapfor42/(.+)$")] ~= nil end
function getFileReader(path)
    if unreadable[path] or files[path] == nil then return nil end
    local lines, i = {}, 0
    for line in (files[path] .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    if files[path] == "" then lines = {} end
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end
local writes, diskFull = {}, false -- writes＝每次開檔寫入 { 路徑, 是不是接在檔尾, 寫了什麼 }
function getFileWriter(path, _, append)
    if not append then files[path] = "" end
    local rec = { path = path, append = append, text = "" }
    writes[#writes + 1] = rec
    return { write = function(_, text)
        if diskFull then return end -- PrintWriter 遇到磁碟錯誤不拋例外
        files[path] = (files[path] or "") .. text
        rec.text = rec.text .. text
    end, close = function() end }
end
function getFileInput(path)
    if files[path] == nil then return nil end
    return { available = function() return #files[path] end, close = function() end }
end

local handlers = {}
Events = setmetatable({}, { __index = function(t, name)
    local e = {
        Add = function(fn) handlers[name] = handlers[name] or {}; table.insert(handlers[name], fn) end,
        Remove = function(fn)
            local list = handlers[name] or {}
            for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end
        end,
    }
    rawset(t, name, e)
    return e
end })
local function fire(name, ...)
    local list = {}
    for i, fn in ipairs(handlers[name] or {}) do list[i] = fn end
    for _, fn in ipairs(list) do fn(...) end
end
local function hooked(name) return handlers[name] ~= nil and #handlers[name] > 0 end

local nowMs = 1000
function getTimestampMs() return nowMs end
local hours = 100
function getGameTime() return { getWorldAgeHours = function() return hours end } end
function getWorld() return { getGameMode = function() return "Sandbox" end, getWorld = function() return "w1" end } end
local client = false
function isClient() return client end
function isServer() return false end
-- Java 繼承：角色、載具、屍體都是 IsoMovingObject（BaseVehicle.java:182、IsoDeadBody.java:132）
local MOVING = { IsoPlayer = true, BaseVehicle = true, IsoDeadBody = true }
function instanceof(o, cls) return o._cls == cls or (cls == "IsoMovingObject" and MOVING[o._cls] == true) end
function getText(key, ...)
    local args = { ... }
    if #args == 0 then return key end
    return key .. "(" .. table.concat(args, "|") .. ")"
end
function getTexture() return { tex = true } end
function ZombRand() return 0 end

-- 世界：格子、物件、容器、房間、建築
local function container(ctype, items, looted)
    local list = {}
    for i = 1, items do list[i] = i end
    local c = { _cls = "ItemContainer", items = list, looted = looted, getType = function() return ctype end,
        getItems = function() return jlist(list) end, getParent = function() return nil end }
    c.isHasBeenLooted = function() return c.looted end
    c.isExplored = function() return c.explored == true end
    return c
end
local loadedChunks = {}
local function loadChunks(x, y, w, h, on)
    for cx = math.floor(x / 8), math.floor((x + w - 1) / 8) do
        for cy = math.floor(y / 8), math.floor((y + h - 1) / 8) do loadedChunks[cx .. "," .. cy] = on end
    end
end
local squares = {}
local scanned = 0
local msPerSquare = 0
local function square(x, y, z, def)
    local sq = { objs = {} }
    sq.getX = function() return x end
    sq.getY = function() return y end
    sq.getZ = function() return z end
    sq.getBuildingDef = function() return def end
    sq.isOverlayDone = function() return sq.fresh ~= true end -- fresh＝還沒做過第一次裝填
    sq.getObjects = function()
        scanned = scanned + 1
        nowMs = nowMs + msPerSquare
        return jlist(sq.objs)
    end
    squares[x .. "," .. y .. "," .. z] = sq
    return sq
end
local function object(sq, cls, conts)
    local o = { _cls = cls, conts = conts or {} }
    o.getContainerCount = function() return #o.conts end
    o.getContainerByIndex = function(_, i) return o.conts[i + 1] end
    o.getContainer = function() return o.conts[1] end
    o.getSquare = function() return sq end
    for _, c in ipairs(o.conts) do c.getParent = function() return o end end
    sq.objs[#sq.objs + 1] = o
    return o
end
local defId = 0
local function building(x, y, w, h)
    defId = defId + 1
    local def = { id = defId, rooms = {}, x = x, y = y, w = w, h = h }
    -- 引擎的識別碼是 64 位元整數，到 Lua 變成 double：cellY ≥ 32 起隔壁兩棟是同一個數字，只有字串分得出來
    def.getID = function() return math.floor(def.id / 2) end
    def.getIDString = function() return tostring(def.id) end
    def.getX = function() return x end
    def.getY = function() return y end
    def.getW = function() return w end
    def.getH = function() return h end
    def.getRooms = function() return jlist(def.rooms) end
    def.isUserDefined = function() return def.user == true end
    return def
end
local function room(def, sqs, missing)
    local iso = { getSquares = function() return jlist(sqs) end }
    local rd = { getIsoRoom = function() return not missing and iso or nil end }
    def.rooms[#def.rooms + 1] = rd
    return rd
end
function getCell()
    return {
        getChunk = function(_, cx, cy) return loadedChunks[cx .. "," .. cy] and {} or nil end,
        getGridSquare = function(_, x, y, z) return squares[x .. "," .. y .. "," .. z] end,
    }
end

local players = {}
local function makePlayer(pn, name)
    local p = { def = nil, dead = false }
    p.getCurrentBuildingDef = function() return p.def end
    p.isDead = function() return p.dead end
    p.getUsername = function() return name end
    p.getOnlineID = function() return 1 end
    p.getPlayerNum = function() return pn end
    -- 位置：p.x、p.y 有給就用，否則在所在建築的左上角，不在建築裡就在 0,0
    p.getX = function() return p.x or p.def and p.def:getX() or 0 end
    p.getY = function() return p.y or p.def and p.def:getY() or 0 end
    players[pn] = p
    return p
end
function getSpecificPlayer(pn) return players[pn] end

-- 資源點判定：只有 poiDefs 裡的建築算
local poiDefs = {}
local icons = {} -- 小地圖資源版的圖標（整棟外框）
MinidoracatMiniMapResourceAPI = {
    buildingCategories = function(def) return poiDefs[def.id] and { pharmacy = true } or nil end,
    buildingsIn = function(x, y, w, h, version)
        assert(version == "minimap")
        local out = {}
        for _, b in ipairs(icons) do
            if b.x < x + w and x < b.x + b.w and b.y < y + h and y < b.y + b.h then
                out[#out + 1] = { x = b.x, y = b.y, w = b.w, h = b.h }
            end
        end
        return out, #out
    end,
}
MinidoracatMiniMapPOICategories = { ORDER = { "pharmacy" }, CATEGORIES = { pharmacy = { nameKey = "Cat_pharmacy" } } }

local opts = { ClearedAuto = true, ClearedAutoPct = 90 }
MinidoracatMiniMapCore = {
    ready = true,
    getBoolOption = function(id, d) if opts[id] == nil then return d end return opts[id] end,
    getSliderValue = function(id, d) return opts[id] or d end,
    mapSubMenu = function(context, _, title)
        local sub = { title = title, options = {} }
        sub.addOption = function(self, text, target, fn, ...)
            local o = { text = text, target = target, fn = fn, args = { ... } }
            self.options[#self.options + 1] = o
            return o
        end
        context.subs = context.subs or {}
        context.subs[#context.subs + 1] = sub
        return sub
    end,
}
local Core = MinidoracatMiniMapCore

dofile(LUA .. "shared/MinidoracatMiniMap_ClearedCodec.lua")
dofile(LUA .. "shared/MinidoracatMiniMap_RoadCodec.lua")
dofile(LUA .. "client/MinidoracatMiniMap_Cleared.lua")
dofile(LUA .. "client/MinidoracatMiniMap_ClearedUI.lua")
local C = MinidoracatMiniMapClearedCodec
local CL = Core.Cleared
check(CL ~= nil and Core.clearedTip ~= nil, "模組載入")

local function ticks(n)
    for _ = 1, n do
        fire("OnTick")
        fire("OnTickEvenPaused")
    end
end
-- 搜刮視窗（getPlayerLoot）：選著 selected；list＝右邊那排（合併檢視用）；closed＝"collapsed"／"hidden"
local lootPage = {}
function getPlayerLoot(pn) return lootPage[pn] end
local function page(selected, list, closed)
    local bp = {}
    for i, c in ipairs(list or { selected }) do bp[i] = { inventory = c } end
    return { inventory = selected, backpacks = bp, isCollapsed = closed == "collapsed",
        isReallyVisible = function() return closed ~= "hidden" end }
end
-- 一個一個選起來、各看 ms 毫秒（預設剛好滿 1 秒）
local function open(conts, ms)
    for _, c in ipairs(conts) do
        lootPage[0] = page(c)
        CL.look(0, CL.slots[0], nowMs)
        nowMs = nowMs + (ms or CL.LOOK_MS)
        CL.look(0, CL.slots[0], nowMs)
    end
    lootPage[0] = nil
end
local PATH0 = "MinidoracatMiniMap/cleared/Sandbox/w1_p0.txt"

-- C 資料格式 ----------------------------------------------------------------------------
do
    local m = C.newMark(100, 200, 10, 12)
    m.vh, m.ch, m.cs, m.n, m.s, m.l, m.i, m.oh, m.rh = 12.5, 30.25, "a", 14, 13, 2, 41, 31, 0
    local back = C.fromWire(C.toWire(m))
    check(back and back.x == 100 and back.ch == 30.25 and back.cs == "a" and back.n == 14 and back.i == 41, "C1 wire 來回")
    check(C.fromWire("1,2,3") == nil and C.fromWire("1,2,0,4,0,0,-,0,0,0,0,0,0,0,0") == nil, "C2 wire 欄數或邊長不合拒收")
    check(C.fromWire("1,2,3,4,0,5,-,0,0,0,0,0,0,0,0") == nil, "C3 清空時數與方式不一致拒收")
    local a, b = { x = 0, y = 0, w = 20, h = 20 }, { x = 2, y = 3, w = 18, h = 16 }
    check(C.same(a, b) and C.same(b, a), "C4 地上／地下兩筆外框互相包含中心＝同一棟")
    check(not C.same(a, { x = 15, y = 0, w = 20, h = 20 }), "C5 相鄰建築不算同一棟")
    local st = C.emptyStore()
    st.refreshSeq = 3
    st.origin = "abcd1234"
    m.keys, m.kn, m.ch, m.cs, m.u = { ["0,3,0,counter"] = true, ["2,7,0,fridge"] = true }, 2, 0, "-", true
    st.count, st.marks[1] = 1, m
    local text = C.encodeClient(st)
    local lines = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    local back2 = C.decodeClient(lines, #lines)
    check(back2 and back2.refreshSeq == 3 and back2.count == 1 and back2.marks[1].kn == 2
        and back2.marks[1].keys["2,7,0,fridge"] and back2.marks[1].u == true, "C6 客戶端檔來回（含翻過的容器與待上傳）")
    lines[#lines] = "END\t2"
    local bad, why = C.decodeClient(lines, #lines)
    check(bad == nil and why == "invalid", "C7 END 筆數不符整份拒收")
    lines[#lines] = "END\t1"
    lines[1] = "MMCLEARED\t2\t0"
    bad, why = C.decodeClient(lines, #lines)
    check(bad == nil and why == "unsupported", "C8 版本較新＝unsupported")
    local hex = C.hex("a:b*c")
    check(#hex == 20 and C.unhex(hex) == "a:b*c", "C9 帳號十六進位無損")
    local keys, kn = C.chunkKeys({ x = 6, y = 8, w = 4, h = 1 })
    check(kn == 2 and keys[1] == "0,1" and keys[2] == "1,1", "C10 外框蓋到的 chunk")
    -- B1：外框邊長上限 512（香草最大 273）；chunk 數 O(1) 算，和展開的一樣
    check(C.fromWire("1,2,513,4,0,0,-,0,0,0,0,0,0,0,0") == nil and C.fromWire("1,2,512,4,0,0,-,0,0,0,0,0,0,0,0") ~= nil,
        "C11 外框邊長超過 512 拒收")
    local _, ekn = C.chunkKeys({ x = 15325, y = 2842, w = 273, h = 156 })
    check(C.chunkCost({ x = 15325, y = 2842, w = 273, h = 156 }) == ekn and ekn == 700, "C12 chunk 數 O(1)（香草最大 700）")
    -- B2：合併的另一個外框在左上方＝負的相對座標；寫得出去就要讀得回來
    local neg = C.newMark(100, 100, 10, 10)
    -- 類型 37–40 字元的 MOD 容器：第 1 個和 0.66.0 同一個鍵，不然升級後重掃會把翻過的扣掉
    local long = ("c"):rep(40)
    check(C.containerKey(neg, 97, 95, 0, long, 1) == "-3,-5,0," .. long and C.containerKey(neg, 97, 95, 0, long, 2) == "-3,-5,0,?",
        "C12b 很長的容器類型沿用舊版的鍵，第 2 個起放不下序號才記成 ?")
    neg.vh, neg.s = 5, 1
    neg.keys, neg.kn = { [C.containerKey(neg, 97, 95, -1, "crate", 1)] = true }, 1
    local st2 = C.emptyStore()
    st2.origin = "abcd1234"
    st2.count, st2.marks[1] = 1, neg
    local l2 = {}
    for line in (C.encodeClient(st2) .. "\n"):gmatch("([^\n]*)\n") do l2[#l2 + 1] = line end
    local back3 = C.decodeClient(l2, #l2)
    check(back3 and back3.marks[1].keys["-3,-5,-1,crate"], "C13 負的容器鍵寫入後讀得回來")
    -- N10：超過上限的數字寫出去前夾住，整份讀得回來
    local huge = C.newMark(0, 0, 4, 4)
    huge.vh, huge.n, huge.s, huge.l, huge.i = 1, C.MAX_COUNT + 5, 3, C.MAX_COUNT + 1, C.MAX_COUNT * 2
    local st3 = C.emptyStore()
    st3.origin = "abcd1234"
    st3.count, st3.marks[1] = 1, huge
    local l3 = {}
    for line in (C.encodeClient(st3) .. "\n"):gmatch("([^\n]*)\n") do l3[#l3 + 1] = line end
    local back4 = C.decodeClient(l3, #l3)
    check(back4 and back4.marks[1].n == C.MAX_COUNT and C.fromWire(C.toWire(huge)) ~= nil, "C14 超過上限的數寫檔後讀得回來")
    -- I11／N2：摘要含清空時數與方式（兩位小數正規化）、不含 l、i、oh
    local d1 = C.newMark(0, 0, 4, 4)
    d1.vh, d1.ch, d1.cs, d1.n, d1.s = 10, 20.004, "a", 5, 5
    local d2 = C.fromWire(C.toWire(d1))
    check(C.digest(d1) == C.digest(d2), "C15 線上格式來回摘要一樣")
    d2.ch = 20.5
    check(C.digest(d1) ~= C.digest(d2), "C16 只差清空時數：摘要不同")
    d2.ch, d2.cs = d1.ch, "m"
    check(C.digest(d1) ~= C.digest(d2), "C17 只差清空方式：摘要不同")
    d2.cs, d2.l, d2.i, d2.oh = "a", 7, 99, 123
    check(C.digest(d1) == C.digest(d2), "C18 l、i、oh 不進摘要（出門掃描不觸發重傳）")
    -- 拿過（t，2026-11-08 使用者裁定）：新欄位寫出後讀回一致、進摘要；上傳條件；刷新歸零；舊格式拒收
    d2.t = 1
    check(C.digest(d1) ~= C.digest(d2), "CT1 只差拿過：摘要不同（拿了東西一定上傳）")
    local tw = C.fromWire(C.toWire(d2))
    check(tw and tw.t == 1 and C.digest(tw) == C.digest(d2) and C.fromWire(C.toWire(d1)).t == 0, "CT2 wire 來回保留拿過")
    check(C.fromWire("1,2,3,4,0,0,-,0,0,0,0,0,0,0,2") == nil and C.fromWire("1,2,3,4,0,0,-,0,0,0,0,0,0,0,") == nil,
        "CT3 拿過只收 0／1")
    check(C.fromWire("1,2,3,4,0,0,-,0,0,0,0,0,0,0") == nil, "CT4 舊格式（14 欄，沒有拿過）拒收")
    local r = C.newMark(0, 0, 4, 4)
    r.vh, r.s, r.n = 1, 3, 5
    check(not C.relevant(r) and C.progress(r), "CT5 只翻過沒拿：不上傳，本機仍算有進度")
    r.t = 1
    check(C.relevant(r), "CT6 翻過而且拿過：上傳")
    r.s = 0
    check(not C.relevant(r), "CT7 拿過但沒有翻過進度：不上傳")
    r.t, r.ch, r.cs = 0, 5, "m"
    check(C.relevant(r), "CT8 已清空不論拿沒拿都上傳")
    r.ch, r.cs, r.s, r.t = 0, "-", 2, 1
    C.refresh(r, 7)
    check(r.t == 0 and r.rh == 7 and C.relevant(r), "CT9 刷新：拿過歸零（已刷新照樣上傳）")
    local tst = C.emptyStore()
    tst.origin = "abcd1234"
    local tm = C.newMark(50, 50, 8, 8)
    tm.vh, tm.s, tm.n, tm.t = 3, 1, 4, 1
    tst.count, tst.marks[1] = 1, tm
    local tl = {}
    for line in (C.encodeClient(tst) .. "\n"):gmatch("([^\n]*)\n") do tl[#tl + 1] = line end
    local tb = C.decodeClient(tl, #tl)
    check(tb and tb.marks[1].t == 1, "CT10 帳號檔來回保留拿過")
    -- 舊開發版（B 行少拿過那一欄）：照 invalid 規則整份拒收，不猜
    tl[2] = tl[2]:gsub("\t1\t0$", "\t0")
    local old, owhy = C.decodeClient(tl, #tl)
    check(old == nil and owhy == "invalid", "CT11 舊格式帳號檔（少拿過欄）＝invalid")
end

-- B2-L 讀檔進遊戲：玩家周圍的新 chunk 在帳號檔讀進來前就載完，slot 建立時補套（2026-11-08 E2E）；
-- 分割畫面晚加入的玩家也補套（I12）-----------------------------------------------------------------------
local p0 = makePlayer(0, "alice")
do
    local PATH1 = "MinidoracatMiniMap/cleared/Sandbox/w1_p1.txt"
    local st, m = C.emptyStore(), C.newMark(4000, 4000, 8, 8)
    st.origin = "abcd1234"
    m.vh, m.ch, m.cs = 50, 60, "m"
    st.marks[1], st.count = m, 1
    files[PATH0], files[PATH1] = C.encodeClient(st), C.encodeClient(st)
    fire("LoadChunk", { isNewChunk = function() return true end,
        getGridSquare = function(_, cx) return { getX = function() return 4000 + cx end, getY = function() return 4000 end } end })
    fire("OnGameStart")
    check(CL.slots[0] == nil and CL.newN == 1, "B2-L1 帳號檔還沒讀：先記下")
    ticks(30)
    local got = CL.find(CL.slots[0], m)
    check(got and got.ch == 0 and got.rh == hours, "B2-L2 第一次 tick 讀檔後補套＝已刷新")
    makePlayer(1, "p1")
    ticks(30)
    local got1 = CL.slots[1] and CL.find(CL.slots[1], m)
    check(got1 and got1.ch == 0 and got1.rh == hours, "B2-L3 分割畫面晚加入的玩家：slot 建立時也補套")
    check(CL.slots[0].store.origin == "abcd1234", "B2-L4 讀回來的來源碼照用")
    players[1] = nil
    files[PATH0], files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)] = nil, nil
    files[PATH1], files[MinidoracatMiniMapRoadCodec.backupPath(PATH1)] = nil, nil
    CL.newChunks, CL.newN = {}, 0
    fire("OnGameStart")
    ticks(30)
    check(CL.slots[0] and C.validOrigin(CL.slots[0].store.origin), "B2-L5 新檔建立時配來源碼")
    local noOrigin = C.encodeClient({ refreshSeq = 0, count = 0, marks = {} })
    local nl = {}
    for line in (noOrigin .. "\n"):gmatch("([^\n]*)\n") do nl[#nl + 1] = line end
    check(C.decodeClient(nl, #nl) == nil, "B2-L6 沒有來源碼的檔頭不收（從未發布的舊格式，乾淨切換）")
end

-- V 去過 -------------------------------------------------------------------------------
local pharm = building(64, 64, 16, 16)
poiDefs[pharm.id] = true
local house = building(200, 200, 8, 8)
local sqs = {}
for x = 64, 79 do
    for y = 64, 79 do sqs[#sqs + 1] = square(x, y, 0, pharm) end
end
local counter = container("counter", 3, false)
local fridge = container("fridge", 0, true)
object(sqs[1], "IsoObject", { counter })
object(sqs[20], "IsoObject", { fridge })
for k = 1, 8 do object(sqs[40 + k], "IsoObject", { container("crate" .. k, 1, false) }) end
object(sqs[60], "IsoDeadBody", { container("corpse", 5, false) })
object(sqs[61], "IsoThumpable", { container("crate", 2, false) })
object(sqs[62], "IsoCompost", { container("composter", 2, false) })
room(pharm, sqs)
loadChunks(64, 64, 16, 16, true)
do
    local rev0 = Core.clearedRevision()
    p0.def = house
    ticks(30)
    local homes = CL.slots[0].homes
    check(CL.slots[0].store.count == 0 and homes.count == 1 and homes.marks[1].home == true and homes.marks[1].x == 200,
        "V1 一般房子記在另一本（2026-12-24：全部房子都記）")
    p0.def = pharm
    ticks(30)
    local st = CL.slots[0].store
    eq(st.count, 1, "V2 走進資源點建築記一筆")
    check(st.marks[1].vh == hours and st.marks[1].x == 64, "V3 去過時數與外框")
    check(Core.clearedRevision() > rev0, "V4 新去過一棟會遞增 revision")
    ticks(5)
    local m = st.marks[1]
    eq(m.n, 10, "S1 容器數排除屍體、玩家蓋的箱子、堆肥箱")
    eq(m.l, 1, "S2 被拿過的容器數")
    eq(m.i, 3 + 0 + 8, "S3 物品總數")
    check(not hooked("OnTickEvenPaused"), "S4 沒有工作就拆掉 OnTickEvenPaused")
end

-- T 翻過與自動已清空 -------------------------------------------------------------------
local outside = container("counter", 1, false)
local outSq = square(300, 300, 0, house)
object(outSq, "IsoObject", { outside })
do
    local m = CL.slots[0].store.marks[1]
    local s = CL.slots[0]
    local rev0 = Core.clearedRevision()
    -- 走過去＝視窗列出周圍的櫃子、選到的一直換：不算（2026-12-24 使用者裁定「真的打開才算」）
    open({ counter, fridge, counter, fridge }, CL.LOOK_MS - 1)
    eq(m.s, 0, "T1 選著不到 1 秒不算翻過")
    lootPage[0] = page(counter, { counter, fridge })
    CL.look(0, s, nowMs)
    nowMs = nowMs + 600
    lootPage[0] = page(fridge, { counter, fridge })
    CL.look(0, s, nowMs)
    nowMs = nowMs + 600
    lootPage[0] = page(counter, { counter, fridge })
    CL.look(0, s, nowMs)
    nowMs = nowMs + 600
    CL.look(0, s, nowMs)
    eq(m.s, 0, "T1b 換走就重新計時（不累加）")
    for _, closed in ipairs({ "collapsed", "hidden" }) do
        lootPage[0] = page(counter, nil, closed)
        CL.look(0, s, nowMs)
        nowMs = nowMs + 5000
        CL.look(0, s, nowMs)
        eq(m.s, 0, "T1c 視窗收起或沒開不算（" .. closed .. "）")
    end
    lootPage[0] = page(counter)
    CL.look(0, s, nowMs)
    eq(m.s, 0, "T1d 收起期間不計時，再打開從頭算")
    nowMs = nowMs + CL.LOOK_MS
    CL.look(0, s, nowMs)
    eq(m.s, 1, "T2 選著滿 1 秒＝翻過")
    eq(CL.code(0, m), 5, "T2b 狀態＝翻過一部分")
    open({ fridge, outside })
    eq(m.s, 2, "T3 別棟的容器不算")
    open({ counter })
    eq(m.s, 2, "T4 同一個容器不重複算")
    eq(Core.clearedRevision(), rev0 + 1, "T5 進度不觸發重建（只有第一次有進度那一次）")
    -- 合併檢視（Proximity Inventory 的 proxInv）：看得到列出的每一個，但真的容器才算
    local prox = container("proxInv", 0, false)
    prox.getParent = function() return nil end
    local list = { prox }
    for k = 1, 6 do list[k + 1] = sqs[40 + k].objs[1].conts[1] end
    lootPage[0] = page(prox, list)
    CL.look(0, s, nowMs)
    nowMs = nowMs + CL.LOOK_MS
    CL.look(0, s, nowMs)
    lootPage[0] = nil
    eq(m.s, 8, "T6 合併檢視：列出的 6 個都算（8/10）")
    eq(m.ch, 0, "T7 未達 90% 不自動清空")
    -- 每 CHECK_TICKS 看一次就夠：整條 OnTick 走一遍
    lootPage[0] = page(sqs[47].objs[1].conts[1])
    ticks(CL.CHECK_TICKS)
    eq(m.s, 8, "T8a 剛選到")
    nowMs = nowMs + CL.LOOK_MS
    ticks(CL.CHECK_TICKS)
    lootPage[0] = nil
    check(m.ch == hours and m.cs == "a" and m.keys == nil, "T8 達 90% 自動清空、丟掉容器清單")
end

-- F 帳號檔 -----------------------------------------------------------------------------
do
    nowMs = nowMs + 5000
    ticks(30)
    check(files[PATH0] ~= nil and files[PATH0]:find("^MMCLEARED\t1\t0") ~= nil, "F1 延遲寫檔")
    check(files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)] ~= nil, "F2 先寫備份")
    CL.slots[0] = nil
    local s = CL.slot(0)
    check(s.store.count == 1 and s.store.marks[1].ch == hours and s.store.marks[1].n == 10, "F3 重新讀回")
    files[PATH0] = "MMCLEARED\t1\t0\nB\tbroken\nEND\t1"
    CL.slots[0] = nil
    s = CL.slot(0)
    check(s.store.count == 1 and not s.readOnly, "F4 主檔壞了讀備份")
    unreadable[PATH0] = true
    local bak = files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)]
    files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)] = nil
    CL.slots[0] = nil
    s = CL.slot(0)
    check(s.readOnly, "F5 檔在卻打不開、也沒有備份＝只讀")
    files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)] = bak
    s.dirtyAt = 0
    local before = files[PATH0]
    CL.save(s)
    eq(files[PATH0], before, "F6 只讀不覆寫")
    unreadable[PATH0] = nil
    local keep, keepBak = files[PATH0], files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)]
    files[PATH0] = "MMCLEARED\t9\t0\nEND\t0"
    CL.slots[0] = nil
    s = CL.slot(0)
    check(s.readOnly and s.store.count == 0, "F7 版本較新＝只讀（不退回備份、不降級抹資料）")
    files[PATH0], files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)] = "junk", "MMCLEARED\t9\t0\nEND\t0"
    CL.slots[0] = nil
    s = CL.slot(0)
    check(s.readOnly, "F8 主檔壞、備份是較新版本＝只讀（不連備份一起覆寫）")
    files[PATH0], files[MinidoracatMiniMapRoadCodec.backupPath(PATH0)] = keep, keepBak
    CL.slots[0] = nil
    s = CL.slot(0)
    local realWrite = MinidoracatMiniMapRoadCodec.writeSafe
    MinidoracatMiniMapRoadCodec.writeSafe = function() return false end
    CL.save(s)
    MinidoracatMiniMapRoadCodec.writeSafe = realWrite
    check(s.dirtyAt ~= nil, "F9 寫檔失敗留著下次再寫")
    s.dirtyAt = nil
    -- I4：第一次存檔中斷（備份寫了、主檔還沒有）＝讀備份、可寫
    local Codec = MinidoracatMiniMapRoadCodec
    keep, keepBak = files[PATH0], files[Codec.backupPath(PATH0)]
    files[PATH0] = nil
    CL.slots[0] = nil
    s = CL.slot(0)
    check(s.store.count == 1 and not s.readOnly, "F10 主檔不存在、備份在＝讀備份、可寫")
    -- I5：主檔打不開、備份讀得到＝畫面用備份，但只讀（不拿備份覆寫內容不明的主檔）
    files[PATH0] = keep
    unreadable[PATH0] = true
    CL.slots[0] = nil
    s = CL.slot(0)
    check(s.store.count == 1 and s.readOnly, "F11 主檔打不開、備份讀得到＝只讀")
    unreadable[PATH0] = nil
    files[PATH0], files[Codec.backupPath(PATH0)] = keep, keepBak
    CL.slots[0] = nil
    s = CL.slot(0)
    p0.def = pharm
    CL.slots[0].lastDefId = pharm.id
    CL.slots[0].lastDef = pharm
    CL.slots[0].cur = CL.slots[0].store.marks[1]
end

-- B1 再走進去比對 ------------------------------------------------------------------------
local function rescanEnter()
    local s = CL.slots[0]
    CL.queue(0, s, s.cur, pharm, "enter")
    ticks(3)
end
do
    local m = CL.slots[0].store.marks[1]
    m.l, m.i = 5, 20 -- 上次出門時：5 個被拿過、20 件物品（這次 1 個、11 件）
    rescanEnter()
    check(m.ch > 0, "B1-1 被拿過的變少但物品也變少（搬走家具）不算刷新")
    m.l, m.i = 0, 30
    rescanEnter()
    check(m.ch > 0, "B1-2 被拿過的變多、物品變少（自己拿東西）不算刷新")
    m.l, m.i = 5, 2
    rescanEnter()
    check(m.ch == 0 and m.s == 0 and m.rh == hours and CL.code(0, m) == 4,
        "B1-3 被拿過的變少而且物品變多＝補過貨，標已刷新（同 B2、B3）")
end

-- B1 大型建築：進門時沒整棟載入，補掃到整棟的那次不比：人已經在裡面 30 秒，搬走一個空箱再放東西就會像補貨 ----------
do
    local mall = building(500, 500, 16, 16)
    poiDefs[mall.id] = true
    local sq = square(500, 500, 0, mall)
    object(sq, "IsoObject", { container("shelf", 11, false) })
    room(mall, { sq })
    local function visit(l, i) -- 上次出門時 l 個被拿過、i 件；這次先缺一塊、之後補掃到整棟（0 個被拿過、11 件）
        loadChunks(500, 500, 16, 16, true)
        p0.def = mall
        ticks(30)
        p0.def = nil
        ticks(30)
        local m = CL.find(CL.slots[0], CL.defBox(mall))
        Core.clearedSet(0, m, true)
        m.l, m.i = l, i
        loadChunks(508, 508, 8, 8, false)
        p0.def = mall
        ticks(30)
        check(m.ch > 0 and m.l == l and CL.slots[0].rescanAt ~= nil, "B1-4 前提：沒整棟載入，排定補掃、不動基準")
        loadChunks(500, 500, 16, 16, true)
        nowMs = nowMs + CL.RESCAN_MS + 1
        ticks(30)
        return m
    end
    local m = visit(3, 2)
    check(m.ch > 0 and m.l == 0 and m.i == 11, "B1-5 補掃到整棟：只更新基準，不改標")
end

-- S5 預算：4 萬格分好幾個 tick 掃完，每個 tick 不超過預算 ----------------------------------
do
    local mall = building(1000, 1000, 200, 200)
    poiDefs[mall.id] = true
    local big = {}
    for x = 1000, 1199 do
        for y = 1000, 1199 do big[#big + 1] = square(x, y, 0, mall) end
    end
    room(mall, big)
    loadChunks(1000, 1000, 200, 200, true)
    msPerSquare = 0.01
    p0.def = mall
    ticks(30)
    local tickCount, maxPerTick = 0, 0
    local s = CL.slots[0]
    while hooked("OnTickEvenPaused") and tickCount < 1000 do
        local before = scanned
        fire("OnTickEvenPaused")
        tickCount = tickCount + 1
        if scanned - before > maxPerTick then maxPerTick = scanned - before end
    end
    check(tickCount > 50, "S5 4 萬格分成多個 tick（" .. tickCount .. "）")
    check(maxPerTick <= CL.SCAN_BUDGET_MS / msPerSquare + CL.CHECK_EVERY, "S6 每 tick 不超過預算（" .. maxPerTick .. " 格）")
    eq(s.cur.n, 0, "S7 沒有容器的商場 n＝0")
    msPerSquare = 0
end

-- S8 整棟沒載入：不更新容器數、不自動清空、之後補掃 ---------------------------------------------
do
    local shop = building(400, 400, 16, 16)
    poiDefs[shop.id] = true
    local ss = {}
    for x = 400, 415 do ss[#ss + 1] = square(x, 400, 0, shop) end
    local c1 = container("shelf", 1, false)
    object(ss[1], "IsoObject", { c1 })
    room(shop, ss)
    loadChunks(400, 400, 16, 16, true)
    loadChunks(408, 408, 8, 8, false)
    p0.def = shop
    ticks(33)
    local s = CL.slots[0]
    local m = s.cur
    eq(m.n, 0, "S8 有 chunk 沒載入時不記容器總數")
    check(s.rescanAt ~= nil, "S9 排定之後補掃")
    open({ c1 })
    check(m.s == 1 and m.ch == 0, "S10 只顯示翻過幾個，不自動清空")
    loadChunks(400, 400, 16, 16, true)
    nowMs = nowMs + CL.RESCAN_MS + 1
    ticks(33)
    check(m.n == 1 and m.ch > 0, "S11 補掃到整棟後算出總數並自動清空")
end

-- S12 掃到一半，房間的格子清單變少（兩個 tick 之間 chunk 卸載，IsoRoom.removeSquare）：不丟錯、這次不算整棟、排定補掃 ----
do
    local hall = building(2000, 2000, 100, 10)
    poiDefs[hall.id] = true
    local hs = {}
    for x = 2000, 2099 do
        for y = 2000, 2009 do hs[#hs + 1] = square(x, y, 0, hall) end
    end
    -- 真的 ArrayList.get 超出範圍會丟例外（jlist 只回 nil）
    local live = { size = function() return #hs end, get = function(_, i)
        if i >= #hs then error("IndexOutOfBoundsException: Index " .. i .. " out of bounds for length " .. #hs) end
        return hs[i + 1]
    end }
    hall.rooms[1] = { getIsoRoom = function() return { getSquares = function() return live end } end }
    loadChunks(2000, 2000, 100, 10, true)
    local warns, warn = 0, CL.warn
    CL.warn = function(...) warns = warns + 1; return warn(...) end
    msPerSquare = 0.01
    p0.def = hall
    local before, n = scanned, 0
    while scanned == before and n < 100 do ticks(1); n = n + 1 end
    check(scanned > before and hooked("OnTickEvenPaused"), "S12-0 前提：掃描已開始、還沒掃完")
    for i = #hs, 401, -1 do hs[i] = nil end
    n = 0
    while hooked("OnTickEvenPaused") and n < 1000 do ticks(1); n = n + 1 end
    eq(warns, 0, "S12 清單變少不丟錯（沒有 Cleared scan 警告）")
    local s = CL.slots[0]
    check(s.cur and s.cur.n == 0 and s.rescanAt ~= nil, "S12 這次不算整棟：不記容器總數、排定補掃")
    CL.warn, msPerSquare = warn, 0
end

-- B2 單機：重新生成的 chunk 碰到已清空的建築＝已刷新 ---------------------------------------------
local function chunkAt(x, y, new)
    return { isNewChunk = function() return new end,
        getGridSquare = function(_, cx) return { getX = function() return x + cx end, getY = function() return y end } end }
end
do
    local s = CL.slots[0]
    local m = CL.find(s, { x = 400, y = 400, w = 16, h = 16 })
    check(m and m.ch > 0, "B2-0 前提：已清空")
    fire("LoadChunk", chunkAt(408, 400, false))
    check(m.ch > 0, "B2-1 不是新的 chunk 不動")
    fire("LoadChunk", chunkAt(800, 800, true))
    check(m.ch > 0, "B2-2 新 chunk 沒碰到不動")
    client = true
    fire("LoadChunk", chunkAt(408, 400, true))
    check(m.ch > 0, "B2-3 多人客戶端不做（伺服器做）")
    client = false
    hours = 150
    fire("LoadChunk", chunkAt(408, 400, true))
    check(m.ch == 0 and m.rh == 150 and m.s == 0, "B2-4 重新生成＝已刷新")
    local code = CL.code(0, { x = 400, y = 400, w = 16, h = 16 })
    eq(code, 4, "B2-5 圖標代碼＝已刷新")
    p0.def = house
    ticks(30)
    p0.def = building(400, 400, 16, 16)
    poiDefs[p0.def.id] = true
    ticks(30)
    check(m.rh == 0, "B2-6 再走進去變回去過")
end

-- B4 單機：箱子被重新裝填＝已刷新，不必走進去；第一次裝填不算 -----------------------------------------------
do
    local shop = building(5000, 3000, 10, 10)
    poiDefs[shop.id] = true
    local sq = square(5001, 3001, 0, shop)
    local crate, fridge, freezer = container("crate", 4, false), container("fridge", 4, false), container("freezer", 4, false)
    object(sq, "IsoObject", { crate })
    object(sq, "IsoObject", { fridge, freezer })
    room(shop, { sq })
    loadChunks(5000, 3000, 10, 10, true)
    local box = CL.defBox(shop)
    local m
    -- 進門、標已清空、出門；looted＝箱子被拿過
    local function cleared(looted)
        client = false
        p0.def = shop
        ticks(30)
        m = CL.find(CL.slots[0], box)
        Core.clearedSet(0, m, true)
        p0.def = nil
        ticks(30)
        crate.looted, fridge.looted, freezer.looted, sq.fresh = looted, false, false, nil
        crate.explored = looted or nil -- 被拿過的一定打開過（原版重生只補這種，LootRespawn.java:139）
    end
    -- 引擎裝填完就發事件，「被拿過」之後才改（LootRespawn.java:159-162、LocationRefresh.lua refill）
    local function fill(cont, after)
        fire("OnFillContainer", "pharmacy", "crate", cont)
        if after ~= nil then cont.looted = after end
        ticks(10)
    end
    cleared(true)
    hours = 160
    fill(crate, false)
    check(m.ch == 0 and m.rh == 160 and CL.code(0, box) == 4, "B4-1 拿過的箱子補貨：人在外面就變已刷新")
    p0.def = shop
    ticks(30)
    check(CL.code(0, box) == 1 and m.vh > 0, "B4-2 走進去變回去過（同 B2）")
    cleared(false)
    fill(fridge)
    check(CL.code(0, box) == 4, "B4-3 沒拿過的箱子重裝、沒人在裡面：已刷新")
    cleared(false)
    fill(freezer)
    check(CL.code(0, box) == 2, "B4-4 第一次打開冷凍庫（第二個容器，站在屋外）不算")
    p0.def = shop
    fill(freezer)
    check(CL.code(0, box) == 2, "B4-5 第一次打開冷凍庫（站在屋內）不算")
    fill(crate)
    check(CL.code(0, box) == 2, "B4-6 人在裡面、沒拿過的箱子裝填不算")
    crate.looted = true
    fill(crate, false)
    check(CL.code(0, box) == 4, "B4-7 人在裡面、拿過的箱子補貨：已刷新")
    cleared(false)
    sq.fresh = true
    fill(crate)
    fill(fridge)
    check(CL.code(0, box) == 2, "B4-8 那一格第一次載入的裝填不算")
    cleared(true)
    fill(crate)
    check(CL.code(0, box) == 2 and C.fillN == 0, "B4-9 原版重生沒抽到新東西（還是被拿過）不算")
    local items = crate.getItems
    crate.getItems = function() return jlist({}) end
    fill(crate, false)
    check(CL.code(0, box) == 2, "B4-10 重裝後是空的不算")
    crate.getItems = items
    for _, cls in ipairs({ "IsoDeadBody", "IsoThumpable", "IsoCompost", "IsoWorldInventoryObject", "BaseVehicle", "IsoPlayer" }) do
        local c = container("crate", 4, true)
        object(sq, cls, { c })
        fill(c, false)
        sq.objs[#sq.objs] = nil
        check(CL.code(0, box) == 2, "B4-11 不計入的物件不算：" .. cls)
    end
    fill(container("bag", 4, true), false) -- 沒有所屬物件的（背包）
    fill({ _cls = "ItemPickerContainer" }) -- 引擎給分配表而不是容器（ItemPickerJava.java:629）
    check(CL.code(0, box) == 2, "B4-12 背包與分配表不算、不丟錯")
    client = true
    crate.looted = true
    fill(crate, false)
    check(C.fillN == 0 and CL.code(0, box) == 2, "B4-13 多人客戶端不做（伺服器做）")
    cleared(false)
    m.ch, m.cs, m.s, m.n = 0, "-", 1, 3
    fill(crate)
    check(CL.code(0, box) == 4 and m.s == 0, "B4-14 只翻過一部分的也變已刷新")
    p0.def = shop
    ticks(30)
    p0.def = nil
    ticks(30)
    fill(crate)
    check(CL.code(0, box) == 1, "B4-15 只有去過的不變")
    -- 同一處有兩棟（地下酒吧上面的民宅）：各算各的
    local house2 = building(5000, 3000, 10, 10)
    local hc = container("crate", 4, false)
    object(square(5002, 3002, 0, house2), "IsoObject", { hc })
    cleared(false)
    fill(hc)
    check(m.ch > 0 and m.rh == 0, "B4-16 疊在一起的民宅補貨，資源點不變（沒有圖標可以分辨時也一樣）")
    -- 同一本裡中心互含、外框不同的另一層
    local cellar = building(5001, 3001, 8, 8)
    poiDefs[cellar.id] = true
    local cc = container("crate", 4, true)
    object(square(5003, 3003, -1, cellar), "IsoObject", { cc })
    check(C.same(CL.defBox(cellar), m), "B4-16b 前提：中心互含")
    fill(cc, false)
    check(m.ch > 0 and m.rh == 0, "B4-16b 另一層補貨，這一層不變")
    -- 讀檔：事件在帳號檔讀進來之前就發了；分割畫面還沒加入的玩家也要改到
    local p1 = makePlayer(1, "p1")
    p1.def = shop
    ticks(30)
    Core.clearedSet(1, CL.find(CL.slots[1], box), true)
    p1.def = nil
    ticks(30)
    CL.flush()
    players[1] = nil
    CL.slots[0], CL.slots[1], CL.adopted = nil, nil, nil
    crate.looted = true
    fire("OnFillContainer", "pharmacy", "crate", crate)
    crate.looted = false
    fire("OnGameStart")
    ticks(10)
    check(CL.code(0, box) == 4, "B4-17 讀檔時的補貨：帳號檔讀進來後補套")
    local s1 = CL.slots[1]
    check(s1 and CL.find(s1, box).rh == hours, "B4-18 還沒加入的分割畫面玩家也改到")
    CL.slots[1], CL.adopted = nil, nil
    -- 沒去過、手動標的：第一次有人走近的裝填不算，之後真的補貨才算
    local far = building(5100, 3000, 10, 10)
    poiDefs[far.id] = true
    local fsq = square(5101, 3001, 0, far)
    local fc = container("crate", 4, false)
    object(fsq, "IsoObject", { fc })
    fsq.fresh = true
    Core.clearedSet(0, CL.defBox(far), true)
    fill(fc)
    check(CL.code(0, CL.defBox(far)) == 2, "B4-19 沒去過就手動標的：第一次走近的裝填不算")
    fsq.fresh = nil
    fill(fc)
    check(CL.code(0, CL.defBox(far)) == 4, "B4-20 之後補貨就算")
    -- 已載入的格子上新出現的第一個容器（玩家焊的桶爐）等有人打開才裝填；站在門外 1 格也打得開
    cleared(false)
    p0.x, p0.y = 4999.5, 3001.5
    fill(crate)
    check(CL.code(0, box) == 2, "B4-21 有人貼在屋外、沒拿過的箱子裝填不算")
    p0.x = 4997.5
    crate.explored = true
    fill(crate)
    check(CL.code(0, box) == 2, "B4-21b 沒拿過又還是「打開過」的箱子補裝不算（可能一件都沒加）")
    crate.explored = nil
    fill(crate)
    check(CL.code(0, box) == 4, "B4-22 離外框超過 2 格就算")
    p0.x, p0.y = nil, nil
    -- 補貨之後手動再標已清空：走進去不能拿補貨前的基準再改一次
    cleared(true)
    m.l, m.i = 1, 0
    fill(crate, false)
    check(CL.code(0, box) == 4, "B4-23 前提：已刷新")
    Core.clearedSet(0, m, true)
    p0.def = shop
    ticks(30)
    check(CL.code(0, box) == 2, "B4-23 補貨後手動再標，走進去還是已清空")
    p0.def = nil
    ticks(30)
    -- 出門掃描掃到一半補貨：那次的數字是補貨前的，不能寫回當基準
    crate.looted = true
    p0.def = shop
    ticks(30)
    Core.clearedSet(0, m, true)
    p0.def = nil
    CL.sync(0, CL.slots[0], p0, nowMs)
    local job = CL.jobs[CL.jobN]
    CL.scanSquare(job, sq)
    check(job.l == 1, "B4-25 前提：掃到補貨前被拿過的箱子")
    job.full, job.ri = true, job.rn -- 其他格都掃完了，下一個 tick 收工
    fire("OnFillContainer", "pharmacy", "crate", crate)
    crate.looted = false
    fire("OnTickEvenPaused") -- 掃描每個 tick 都跑，比確認補貨的 CL.tick（每 10 個 tick）早
    check(m.rh > 0 and m.l == 0 and CL.jobN == 0, "B4-25 掃到一半補貨：改標，舊的數字不寫回，人在外面不重掃")
    -- 只有去過的（取消過已清空）補貨：不改標，但舊基準作廢，之後手動再標、走進去還是已清空
    Core.clearedSet(0, m, true)
    Core.clearedSet(0, m, false)
    m.l, m.i, m.rh = 1, 0, 0
    crate.looted, crate.explored = true, true
    fill(crate, false)
    check(CL.code(0, box) == 1 and m.l == 0, "B4-26 只有去過的：不改標，舊基準作廢")
    Core.clearedSet(0, m, true)
    p0.def = shop
    ticks(30)
    check(CL.code(0, box) == 2 and m.i > 0, "B4-26 之後手動再標，走進去還是已清空")
    p0.def = nil
    ticks(30)
    -- 民宅的 B1 看的是「拿過」：搬走拿過的那個容器後 s=0、t=1
    local home = building(2200, 2600, 8, 8)
    local hc = container("crate", 5, false)
    local hsq = square(2203, 2603, 0, home)
    object(hsq, "IsoObject", { hc })
    room(home, { hsq })
    loadChunks(2200, 2600, 8, 8, true)
    p0.def = home
    ticks(30)
    local hm = CL.slots[0].cur
    p0.def = nil
    ticks(30)
    hm.t, hm.i, hc.looted, hc.explored = 1, 0, true, true
    fire("OnFillContainer", "bedroom", "crate", hc)
    hc.looted = false
    ticks(10)
    check(hm.home and hm.rh == 0 and hm.t == 0, "B4-27 只有去過的民宅：不改標，拿過的記號作廢")
    Core.clearedSet(0, hm, true)
    p0.def = home
    ticks(30)
    check(hm.ch > 0 and hm.i > 0, "B4-27 之後手動再標，走進去還是已清空")
    p0.def = nil
    ticks(30)
    p0.def = nil
    ticks(30)
    Core.clearedSet(0, m, true)
    shop.user = true
    crate.looted = true
    fill(crate, false)
    check(CL.code(0, box) == 2, "B4-24 玩家自己蓋的建築不記")
    shop.user = nil
    p0.def = house
    ticks(30)
end

-- M 手動標記、提示、圖標代碼 -------------------------------------------------------------------
do
    local box = { x = 600, y = 600, w = 10, h = 10 }
    local ctx = { options = {} }
    Core.clearedMenuFill(Core.mapSubMenu(ctx, nil, "t"), 0, box)
    local sub = ctx.subs[1]
    check(#sub.options == 1 and sub.options[1].text == "UI_MinidoracatMiniMap_ClearedSet", "M1 沒標記：只有標為已清空")
    sub.options[1].fn(sub.options[1].target)
    eq(CL.code(0, box), 2, "M2 沒去過也能標已清空")
    ctx = { options = {} }
    Core.clearedMenuFill(Core.mapSubMenu(ctx, nil, "t"), 0, box)
    sub = ctx.subs[1]
    check(#sub.options == 2 and sub.options[1].text == "UI_MinidoracatMiniMap_ClearedUnset"
        and sub.options[2].text == "UI_MinidoracatMiniMap_ClearedForget", "M3 已清空：取消、忘記這裡")
    sub.options[1].fn(sub.options[1].target)
    eq(CL.code(0, box), nil, "M4 沒去過的取消＝整筆刪掉")
    local visited = { x = 64, y = 64, w = 16, h = 16 }
    Core.clearedSet(0, visited, true)
    Core.clearedSet(0, visited, false)
    eq(CL.code(0, visited), 1, "M5 去過的取消＝退回去過")
    Core.clearedForget(0, visited)
    eq(CL.code(0, visited), nil, "M6 忘記這裡")
    -- 提示
    hours = 200
    Core.clearedSet(0, visited, true)
    local z = { bx = 64, by = 64, bw = 16, bh = 16 }
    eq(Core.clearedTip(0, z, "Pharmacy"), "UI_MinidoracatMiniMap_ClearedTip(Pharmacy|UI_MinidoracatMiniMap_ClearedStateCleared("
        .. "UI_MinidoracatMiniMap_ClearedByManual|UI_MinidoracatMiniMap_ClearedToday))", "M7 已清空提示")
    eq(Core.clearedTip(0, { bx = 5000, by = 5000, bw = 4, bh = 4 }, "Bar"), "Bar", "M8 沒標記的提示不變")
    -- 隊友
    CL.team[0] = { n = 1, list = { { a = "bob", m = (function()
        local tm = C.newMark(700, 700, 10, 10); tm.ch, tm.cs, tm.n, tm.s = 150, "a", 10, 9; return tm end)() } } }
    CL.bump()
    eq(CL.code(0, { x = 700, y = 700, w = 10, h = 10 }), 3, "M9 隊友已清空＝代碼 3")
    -- 圖標重建
    check(Core.clearedBuildStart(), "M10 有資料就查")
    local mk, own = Core.clearedZoneMarks(64, 64, 16, 16)
    check(mk and mk[0] == 2 and not own, "M11 沒去過、只手動標已清空：有代碼，但不算去過（I8）")
    local mk2, own2 = Core.clearedZoneMarks(700, 700, 10, 10)
    check(mk2 and mk2[0] == 3 and not own2, "M12 隊友的不算自己去過")
    CL.find(CL.slots[0], visited).vh = 150 -- 去過、再取消已清空＝留下只有去過
    Core.clearedSet(0, visited, false)
    Core.clearedBuildStart()
    local mk3, own3 = Core.clearedZoneMarks(64, 64, 16, 16)
    check(mk3 and mk3[0] == 1 and own3, "M13 只有去過的給代碼 1（白點畫不畫由 _Zones.lua 決定），也算去過")
end

-- S7 忘記這裡／取消已清空先確認、做完回報；標為已清空不必（2026-12-12 定案）-------------------------
do
    local box = { x = 900, y = 900, w = 10, h = 10 }
    local prompts, msgs = {}, {}
    Core.confirmPrompt = function(pn, text, okKey, run)
        prompts[#prompts + 1] = { pn = pn, text = text, okKey = okKey, run = run }
    end
    Core.navMessage = function(pn, text, good) msgs[#msgs + 1] = { pn = pn, text = text, good = good } end
    local function pick(i)
        local ctx = { options = {} }
        Core.clearedMenuFill(Core.mapSubMenu(ctx, nil, "t"), 0, box)
        local o = ctx.subs[1].options[i]
        o.fn(o.target)
        return o.text
    end
    eq(pick(1), "UI_MinidoracatMiniMap_ClearedSet", "S7-1 第一項是標為已清空")
    eq(#prompts, 0, "S7-1 標為已清空不必確認")
    eq(CL.code(0, box), 2, "S7-1 直接標上")
    eq(pick(1), "UI_MinidoracatMiniMap_ClearedUnset", "S7-2 第一項換成取消已清空")
    eq(#prompts, 1, "S7-2 取消已清空先確認")
    eq(prompts[1].pn, 0, "S7-2 確認框給同一個玩家")
    eq(prompts[1].text, "UI_MinidoracatMiniMap_ClearedUnsetAsk", "S7-2 確認文字")
    eq(prompts[1].okKey, "UI_MinidoracatMiniMap_ClearedUnset", "S7-2 確定鈕沿用選單動詞")
    eq(CL.code(0, box), 2, "S7-2 沒按確定資料不變")
    eq(#msgs, 0, "S7-2 沒按確定不回報")
    prompts[1].run()
    eq(CL.code(0, box), nil, "S7-3 按確定才取消（沒去過＝整筆刪）")
    check(#msgs == 1 and msgs[1].text == "UI_MinidoracatMiniMap_ClearedUnsetDone" and msgs[1].good == true,
        "S7-3 取消後回報一次")
    Core.clearedSet(0, box, true)
    eq(pick(2), "UI_MinidoracatMiniMap_ClearedForget", "S7-4 第二項是忘記這裡")
    check(#prompts == 2 and prompts[2].text == "UI_MinidoracatMiniMap_ClearedForgetAsk"
        and prompts[2].okKey == "UI_MinidoracatMiniMap_ClearedForget", "S7-4 忘記這裡先確認")
    eq(CL.code(0, box), 2, "S7-4 沒按確定不刪")
    prompts[2].run()
    eq(CL.code(0, box), nil, "S7-5 按確定才忘記")
    check(#msgs == 2 and msgs[2].text == "UI_MinidoracatMiniMap_ClearedForgetDone", "S7-5 忘記後回報一次")
    prompts[2].run() -- 同一個確認框被按第二次（紀錄已經沒了）：不再回報成功
    eq(#msgs, 2, "S7-5 已經沒有紀錄時不假回報")
    -- 搜尋視窗模組沒載入（沒有 Core.confirmPrompt）：退回直接執行
    Core.confirmPrompt = nil
    Core.clearedSet(0, box, true)
    pick(2)
    eq(CL.code(0, box), nil, "S7-6 沒有確認框時直接忘記")
    eq(#msgs, 3, "S7-6 直接執行也回報")
    Core.navMessage = nil
end

-- I6 同一格兩個同類型的容器（上下疊的箱子）分開算，分子分母同一集合 --------------------------------------
do
    local shop = building(2000, 2000, 8, 8)
    poiDefs[shop.id] = true
    local a1, a2 = square(2001, 2001, 0, shop), square(2003, 2001, 0, shop)
    local s1, s2, cr = container("shelf", 1, false), container("shelf", 1, false), container("crate", 1, false)
    object(a1, "IsoObject", { s1 })
    object(a1, "IsoObject", { s2 })
    object(a2, "IsoObject", { cr })
    room(shop, { a1, a2 })
    loadChunks(2000, 2000, 8, 8, true)
    p0.def = shop
    ticks(33)
    local s = CL.slots[0]
    local m = s.cur
    eq(m.n, 3, "I6-1 同一格同類型的兩個容器算兩個")
    open({ s1, cr })
    check(m.s == 2 and m.ch == 0, "I6-2 只開了上面那個：還沒翻完")
    open({ s2 })
    check(m.s == 3 and m.ch > 0, "I6-2 全部翻完＝100%，自動清空")
end

-- N1 一筆標記對到兩個 BuildingDef：容器數、翻過只算外框相同的那個 def --------------------------------------
do
    local up = building(3000, 3000, 16, 16)
    local down = building(3002, 3003, 14, 12) -- 中心互相落在對方框內＝同一筆
    poiDefs[up.id], poiDefs[down.id] = true, true
    local upSq, downSq, upC, downC = {}, {}, {}, {}
    for k = 1, 10 do
        upSq[k] = square(3000 + k, 3000, 0, up)
        upC[k] = container("crate", 5, false)
        object(upSq[k], "IsoObject", { upC[k] })
    end
    for k = 1, 5 do
        downSq[k] = square(3002 + k, 3004, -1, down)
        downC[k] = container("crate", 1, true)
        object(downSq[k], "IsoObject", { downC[k] })
    end
    room(up, upSq)
    room(down, downSq)
    loadChunks(3000, 3000, 16, 16, true)
    p0.def = up
    ticks(33)
    local s = CL.slots[0]
    local m = s.cur
    open({ upC[1], upC[2] })
    check(m.n == 10 and m.s == 2, "N1-0 前提：地上 10 個、翻過 2 個")
    p0.def = down
    ticks(33)
    check(s.cur == m and m.n == 10, "N1-1 走到另一個 def：同一筆，但容器數不被地下室的掃描蓋掉")
    open(downC)
    check(m.s == 2 and m.ch == 0, "N1-2 地下室的容器不算翻過，不會沒翻就自動清空")
    -- 地上的出門掃描沒整棟載入：站在地下室時不排補掃
    p0.def = up
    ticks(33)
    p0.def = down
    CL.sync(0, s, p0, nowMs)
    CL.jobs[CL.jobN].full = false
    ticks(33)
    check(s.cur == m and s.rescanAt == nil, "N1-5 地上沒掃完整，人在地下室：不排補掃")
    -- 走到地下室時，地上的出門掃描還沒做完就補貨：不能改掃地下室當地上的基準
    p0.def = up
    ticks(33)
    upC[1].looted = true
    p0.def = down
    CL.sync(0, s, p0, nowMs)
    fire("OnFillContainer", "pharmacy", "crate", upC[1])
    upC[1].looted = false
    C.eachRestocked(CL.restocked)
    ticks(33)
    nowMs = nowMs + CL.RESCAN_MS
    ticks(33)
    check(m.rh > 0 and m.l == 0 and m.n == 10, "N1-3 站在地下室時不拿那一層補掃")
    Core.clearedSet(0, m, true)
    p0.def = up
    ticks(33)
    check(m.ch > 0 and m.rh == 0, "N1-4 手動再標、回到地上：還是已清空")
end

-- N1b 進門掃描還沒做完就收到刷新：容器從 1 個變 2 個，只翻一個不能拿舊的 1 個當分母自動清空 ------------------
do
    local d = building(3100, 3000, 8, 8)
    poiDefs[d.id] = true
    local a, b = container("crate", 3, false), container("fridge", 3, false)
    object(square(3101, 3001, 0, d), "IsoObject", { a })
    local sq2 = square(3102, 3001, 0, d)
    room(d, { squares["3101,3001,0"], sq2 })
    loadChunks(3100, 3000, 8, 8, true)
    p0.def = d
    ticks(33)
    local s = CL.slots[0]
    local m = s.cur
    check(m.n == 1, "N1b-0 前提：上次 1 個容器")
    m.s = 1 -- 翻過一部分的才會被伺服器刷新
    p0.def = nil
    ticks(33)
    object(sq2, "IsoObject", { b })
    p0.def = d
    CL.sync(0, s, p0, nowMs)
    check(CL.applyRefresh(0, { x = m.x, y = m.y, w = m.w, h = m.h, rs = (m.rs or 0) + 1, rh = hours }), "N1b-1 前提：收到刷新")
    local first = CL.jobs[1]
    first.full, first.ri = true, first.rn
    CL.jobs, CL.jobN = {}, 0
    CL.finish(first)
    open({ a })
    check(m.s == 1 and m.ch == 0, "N1b-2 重掃完之前不自動清空")
    ticks(33)
    check(m.n == 2 and m.ch == 0, "N1b-3 重掃後是 2 個，翻過 1 個不算清空")
    open({ b })
    check(m.ch > 0, "N1b-4 兩個都翻過才算")
end

-- N2 出門掃描時才達到自動門檻：已清空要上傳（多人） --------------------------------------------------------
do
    local s = CL.slots[0]
    local m = C.newMark(3500, 3500, 8, 8)
    m.vh, m.n, m.s, m.t = 10, 10, 9, 1 -- 已經會上傳（拿過）：自動清空不改變上傳條件，靠 auto 才標待上傳
    s.store.count = s.store.count + 1
    s.store.marks[s.store.count] = m
    opts.ClearedAutoPct = 90
    client = true
    CL.finish({ mark = m, slot = s, pn = 0, phase = "exit", full = true, n = 10, l = 0, i = 0, seen = {} })
    client = false
    check(m.ch > 0 and m.u == true, "N2-1 容器數沒變、在出門掃描才自動清空：照樣標待上傳")
    m.u = nil
    client = true
    CL.finish({ mark = m, slot = s, pn = 0, phase = "exit", full = true, n = 10, l = 3, i = 1, seen = {} })
    client = false
    check(m.u == nil, "N2-2 只有 l、i 變了：不上傳（也不在對帳摘要裡）")
end

-- K 拿過（2026-11-08 使用者裁定）：原版 ISInventoryTransferAction:perform 做完、真的搬到東西、來源是這棟的計入容器才算 ----
do
    local performed = 0
    -- 假原版：單機 move 時從來源拿走一件；多人照原版把 transactionId 換成下一批的交易（:526）或清成 0（:509-510）
    local origPerform = function(self)
        performed = performed + 1
        if self.move then table.remove(self.srcContainer.items) end
        self.transactionId = self.nextTx or 0
        self.nextTx = nil
    end
    -- 同引擎（LuaManager.java:12060-12070、TransactionManager.java）：0 與沒登記的 id（逾時被丟掉的）兩個都回 true；
    -- 登記的照設定（"no"＝被拒）
    local txState = { [1] = true, [7] = false, [9] = false, [11] = "no" }
    function isItemTransactionDone(id) return id == 0 or txState[id] == nil or txState[id] == true end
    function isItemTransactionRejected(id) return id == 0 or txState[id] == nil or txState[id] == "no" end
    ISInventoryTransferAction = { perform = origPerform }
    local keepSlots = CL.slots
    fire("OnGameStart")
    CL.slots = keepSlots
    check(ISInventoryTransferAction.perform ~= origPerform, "K0 進遊戲時包上原版 perform")
    local kb = building(8000, 8000, 8, 8)
    poiDefs[kb.id] = true
    local k1, k2 = square(8001, 8001, 0, kb), square(8003, 8001, 0, kb)
    local kc1, kc2 = container("crate", 3, false), container("shelf", 2, false)
    object(k1, "IsoObject", { kc1 })
    object(k2, "IsoObject", { kc2 })
    for k = 1, 3 do object(square(8004 + k, 8005, 0, kb), "IsoObject", { container("drawer" .. k, 1, false) }) end
    room(kb, { k1, k2, squares["8005,8005,0"], squares["8006,8005,0"], squares["8007,8005,0"] })
    loadChunks(8000, 8000, 8, 8, true)
    client = true
    p0.def = kb
    ticks(33)
    local s = CL.slots[0]
    local m = s.cur
    check(m and m.n == 5 and m.t == 0, "K-0 前提：走進去、掃到 5 個容器")
    open({ kc1, kc2 })
    check(m.s == 2 and not C.relevant(m) and m.u == nil, "K1 只翻過沒拿：不標待上傳")
    -- tx：多人交易編號（預設 1＝已完成；0＝零時間路徑沒建交易），move：單機假原版真的搬走一件
    local function take(char, src, tx, move)
        local n0 = performed
        ISInventoryTransferAction.perform({ character = char, srcContainer = src, destContainer = {},
            transactionId = tx or 1, move = move })
        return performed == n0 + 1
    end
    local function holder(cls, sq)
        return { _cls = cls, getSquare = function() return sq end }
    end
    local function contOf(parent)
        local c = container("x", 1, false)
        c.getParent = function() return parent end
        return c
    end
    local ran = take(p0, contOf(holder("IsoPlayer", k1)))
    check(ran and m.t == 0, "K2a 從身上拿（來源是角色）不算；原版 perform 照常呼叫")
    take(p0, contOf(holder("BaseVehicle", k1)))
    check(m.t == 0, "K2b 從載具拿不算")
    take(p0, contOf(nil))
    check(m.t == 0, "K2c 背包裡、地上清單（沒有父物件）不算")
    take(p0, contOf(holder("IsoWorldInventoryObject", k1)))
    check(m.t == 0, "K2d 地上的物品不算")
    take(p0, outside)
    check(m.t == 0, "K2e 別棟的容器不算")
    take({ _cls = "IsoPlayer", getPlayerNum = function() return 0 end, isDead = function() return false end,
        getCurrentBuildingDef = function() return kb end }, kc1)
    check(m.t == 0 and m.u == nil, "K2f 別的玩家（不是本機 0 號）的動作不算")
    open({ contOf(holder("BaseVehicle", k1)) })
    check(m.s == 2, "K2g 搜刮視窗選到載具的容器（父物件是 BaseVehicle）不算翻過")
    ran = take(p0, kc1, 0)
    check(ran and m.t == 0 and m.u == nil, "K2h 零時間路徑（物品已不在、沒建交易就 perform）：不算拿過、不上傳")
    ran = take(p0, kc1, 7)
    check(ran and m.t == 0 and m.u == nil, "K2i 多人交易沒完成：不算拿過")
    ran = take(p0, kc1, 11)
    check(ran and m.t == 0, "K2i2 多人交易被拒：不算拿過")
    ran = take(p0, kc1, 12)
    check(ran and m.t == 0 and m.u == nil, "K2i3 多人交易逾時、引擎已丟掉那筆：不算拿過、不上傳")
    local realOn, realBefore = CL.onTransfer, CL.transferBefore
    CL.onTransfer = function() error("boom") end
    ran = take(p0, kc1)
    CL.onTransfer = realOn
    check(ran and m.t == 0, "K2j 判斷丟錯：原版 perform 照常呼叫")
    CL.transferBefore = function() error("boom") end
    ran = take(p0, kc1)
    CL.transferBefore = realBefore
    check(ran and m.t == 0, "K2k 擷取成功證據丟錯：原版 perform 照常呼叫")
    -- 批次：這一批的交易完成、原版接著為下一批建新交易（:526）→ 這次記拿過；下一次 perform 讀到的是沒完成的新交易
    local batch = { character = p0, srcContainer = kc1, destContainer = {}, transactionId = 1, nextTx = 9 }
    ISInventoryTransferAction.perform(batch)
    check(m.t == 1 and batch.transactionId == 9, "K2l 批次：目前這批的交易完成就記拿過（先讀交易編號再呼叫原版）")
    m.t = 0
    ISInventoryTransferAction.perform(batch)
    check(m.t == 0, "K2m 批次：下一批的交易還沒完成，不因為讀到新編號而記拿過")
    local p1 = makePlayer(1, "p1")
    p1.def = kb
    ticks(30)
    local m1 = CL.slots[1] and CL.slots[1].cur
    take(p1, kc1)
    check(m1 and m1.t == 1 and m.t == 0, "K3 分割畫面依 playerNum 分開記")
    players[1] = nil
    take(p0, kc1)
    check(m.t == 1 and C.relevant(m) and m.u == true, "K4 從這棟的容器拿＝拿過，標待上傳")
    CL.save(s)
    CL.slots[0] = nil
    s = CL.slot(0)
    local back = CL.find(s, m)
    check(back and back.t == 1 and back.s == 2, "K5 帳號檔寫出後讀回一致（拿過、翻過數）")
    ticks(30)
    m = s.cur
    check(CL.applyRefresh(0, { x = 8000, y = 8000, w = 8, h = 8, rs = 5, rh = hours }) and m.t == 0 and m.rh == hours,
        "K6 伺服器刷新：拿過歸零")
    opts.ClearedAuto = false
    local function enter(mp, t, ji, jl, n)
        m.rh, m.s, m.t, m.ch, m.cs, m.n, m.l, m.i, m.u = 0, 2, t or 0, 0, "-", n or 5, 5, 2, nil
        m.keys, m.kn = { a = true, b = true }, 2
        client = mp
        CL.finish({ mark = m, g = m.g, slot = s, pn = 0, phase = "enter", full = true, n = n or 5, l = jl or 1, i = ji or 11,
            t = t or 0, seen = m.keys })
        client = true
        return m.rh > 0
    end
    check(not enter(true), "K7 多人只翻過沒拿：B1 不標已刷新（已刷新會上傳）")
    check(m.s == 0 and m.kn == nil and m.keys == nil and m.rh == 0 and m.u == nil and not C.relevant(m),
        "K13 多人只翻過沒拿、物品變多：只清本機進度，不標已刷新、不上傳")
    check(not enter(true, 0, 2) and m.s == 2 and m.kn == 2, "K14 多人只翻過沒拿、物品沒變多：進度保留")
    check(not enter(true, 0, 1) and m.s == 0 and m.rh == 0, "K13b 多人只翻過沒拿、物品變少（重新生成重擲戰利品）：也清本機進度")
    check(not enter(false, 0, 11, 5) and m.s == 2, "K14b 單機物品有變但 B1 不成立（被拿過的沒變少）：進度保留")
    check(not enter(true, 0, 11, 1, 0) and m.s == 2, "K14c 多人容器數還沒掃過（n＝0）：進度保留")
    check(enter(true, 1) and m.t == 0, "K15 多人拿過的照 B1 規則標已刷新（拿過歸零）")
    check(not enter(true, 1, 11, 5) and m.s == 2 and m.t == 1, "K15b 多人拿過的、物品變多但被拿過的沒變少：照 B1 不動，進度保留")
    check(enter(false), "K8 單機只翻過沒拿：B1 照常比對")
    m.ch, m.cs, m.t, m.vh = 5, "m", 1, math.max(m.vh, 1)
    Core.clearedSet(0, m, false)
    check(m.ch == 0 and m.t == 0, "K16 取消已清空：拿過歸零")
    -- 搬移當下同步目前建築：剛進門、還沒到下一次 CHECK_TICKS 就拿完（F2）
    local kb3 = building(8400, 8400, 8, 8)
    poiDefs[kb3.id] = true
    local r1 = square(8401, 8401, 0, kb3)
    local rc = container("crate", 2, false)
    object(r1, "IsoObject", { rc })
    room(kb3, { r1 })
    loadChunks(8400, 8400, 8, 8, true)
    CL.tickN = 0
    p0.def = kb3
    take(p0, rc)
    local mr = s.cur
    check(mr and mr.t == 1 and s.lastDefId == kb3:getIDString(), "K10 進門後還沒輪詢就拿：當下認到這棟、記拿過")
    ticks(33)
    check(s.cur == mr and mr.t == 1 and mr.n == 1, "K10b 下一次輪詢與進門掃描之後仍是拿過")
    -- R1：進門掃描跨 tick，完成前的拿過與搜刮視窗不能繞過 F3 ------------------------------------
    local function house(x, counts)
        local def = building(x, 8400, 8, 8)
        poiDefs[def.id] = true
        local conts, sqs = {}, {}
        for k, cnt in ipairs(counts) do
            local sq = square(x + k, 8401, 0, def)
            conts[k] = container("box" .. k, cnt, false)
            object(sq, "IsoObject", { conts[k] })
            sqs[k] = sq
        end
        room(def, sqs)
        loadChunks(x, 8400, 8, 8, true)
        return def, conts
    end
    -- 走進去整棟掃過、翻過 looks 那幾個容器、再走出去（出門掃描記下物品數）
    local function visitOnce(def, looks)
        p0.def = def
        ticks(33)
        local mk = s.cur
        open(looks)
        p0.def = nil
        ticks(33)
        return mk
    end
    local hb, hc = house(8600, { 2, 2, 2, 2 })
    local ma = visitOnce(hb, { hc[1] })
    table.insert(hc[2].items, 9) -- 別人動過／被重置：總數不同
    p0.def = hb
    CL.tickN = 0
    take(p0, hc[1])
    check(ma and s.cur == ma and s.entering == ma and ma.t == 1 and ma.s == 1 and ma.u == true,
        "R1a 前提：進門還沒掃完就拿，帶舊進度標待上傳")
    ticks(33)
    check(ma.s == 0 and ma.t == 1 and s.drops[C.key(ma)] == true and s.entering == nil,
        "R1a 進門前沒拿過、掃完物品數有變：清本機進度、送 drop 撤掉剛才的上傳，拿過留著")
    local hb2, hc2 = house(8650, { 2, 2 })
    local mb = visitOnce(hb2, { hc2[1] })
    table.insert(hc2[1].items, 9)
    opts.ClearedAuto = true
    p0.def = hb2
    CL.sync(0, s, p0, nowMs)
    open({ hc2[2] })
    check(mb.s == 2 and mb.ch == 0 and mb.u == nil, "R1b 掃描還沒完成：舊進度加新容器到門檻也不自動已清空、不上傳")
    ticks(1)
    check(mb.s == 0 and mb.ch == 0 and mb.u == nil, "R1b 掃完物品數有變：清本機進度，沒有自動已清空")
    opts.ClearedAuto = false
    local hb3, hc3 = house(8700, { 2, 2 })
    local mc = visitOnce(hb3, { hc3[1] })
    opts.ClearedAuto = true
    p0.def = hb3
    CL.sync(0, s, p0, nowMs)
    open({ hc3[2] })
    check(mc.ch == 0, "R1c 前提：掃描還沒完成時不自動判斷")
    ticks(1)
    check(mc.s == 2 and mc.ch > 0 and mc.cs == "a" and s.entering == nil, "R1c 掃完物品數沒變：進度保留，這時才自動已清空")
    local hb4, hc4 = house(8750, { 2, 2 })
    p0.def = hb4
    CL.sync(0, s, p0, nowMs)
    local md = s.cur
    p0.def = nil
    CL.sync(0, s, p0, nowMs)
    check(md and s.entering == nil, "R1d 進門掃描中途出門：狀態清掉")
    ticks(33)
    p0.def = hb4
    ticks(33)
    open({ hc4[1], hc4[2] })
    check(md.ch > 0 and md.cs == "a", "R1d 再進門掃完後，自動判斷照常")
    opts.ClearedAuto = false
    local hb5, hc5 = house(8800, { 2, 2 })
    local me = visitOnce(hb5, { hc5[1] })
    loadChunks(8800, 8400, 8, 8, false)
    opts.ClearedAuto = true
    p0.def = hb5
    CL.sync(0, s, p0, nowMs)
    open({ hc5[2] })
    check(me.ch == 0, "R1e 前提：掃描還沒完成時不自動判斷")
    ticks(1)
    check(me.ch > 0 and s.entering == nil, "R1e 沒整棟載入：finish 用上次的容器數補做自動判斷，不會永遠壓著")
    opts.ClearedAuto = false
    p0.def = nil
    ticks(33)
    -- 單機 B2：只翻過沒拿的本機進度照樣看（C.progress）
    client = false
    local kb2 = building(8200, 8200, 8, 8)
    poiDefs[kb2.id] = true
    local q1, q2 = square(8201, 8201, 0, kb2), square(8203, 8201, 0, kb2)
    local qc = container("crate", 1, false)
    object(q1, "IsoObject", { qc })
    object(q2, "IsoObject", { container("shelf", 1, false) })
    room(kb2, { q1, q2 })
    loadChunks(8200, 8200, 8, 8, true)
    p0.def = kb2
    ticks(33)
    local mq = s.cur
    open({ qc })
    hours = hours + 1
    fire("LoadChunk", chunkAt(8200, 8200, true))
    check(mq and mq.s == 0 and mq.rh == hours, "K9 單機：只翻過沒拿的建築，重新生成的 chunk 照樣標已刷新")
    -- 單機看來源容器物品數（F1）
    take(p0, qc, 0)
    check(mq.t == 0 and #qc.items == 1, "K11 單機：perform 沒搬到東西（物品數沒變）不算拿過")
    take(p0, qc, 0, true)
    check(mq.t == 1 and #qc.items == 0, "K12 單機：來源物品數變少＝拿過")
    opts.ClearedAuto = true
end

-- E 上限：3000 筆，先刪最舊的「只有去過」 ------------------------------------------------------
do
    local s = CL.slot(0)
    local st = s.store
    while st.count < C.MAX_MARKS do
        local m = C.newMark(5000 + st.count * 20, 5000, 10, 10)
        m.vh = 300 + st.count
        st.count = st.count + 1
        st.marks[st.count] = m
    end
    local oldest = nil
    for i = 1, st.count do
        local m = st.marks[i]
        if not C.progress(m) and (not oldest or m.vh < oldest.vh) then oldest = m end
    end
    local added = CL.add(s, { x = 90000, y = 90000, w = 5, h = 5 })
    check(added and st.count == C.MAX_MARKS and oldest.dead, "E1 滿了刪最舊的只有去過")
    -- 只翻過沒拿的（不上傳）本機仍是有進度：滿了不先刪
    local looked = nil
    for i = 1, st.count do
        local m = st.marks[i]
        if not C.progress(m) and (not looked or m.vh < looked.vh) then looked = m end
    end
    looked.s = 1
    CL.add(s, { x = 91000, y = 91000, w = 5, h = 5 })
    check(not looked.dead, "E2 只翻過沒拿的不先刪")
end

-- H 其他房子（民宅檔，2026-12-24 使用者裁定「全部房子都記，民宅只存自己的電腦」）-------------------------------
local PATHH = "MinidoracatMiniMap/cleared/Sandbox/w1_p0_homes.txt"
local BAKH = MinidoracatMiniMapRoadCodec.backupPath(PATHH)
local function fresh() -- 從零開始：沒有檔案、沒有 slot
    for k in pairs(files) do files[k] = nil end
    for k in pairs(unreadable) do unreadable[k] = nil end
    client, players[1], p0.def, lootPage[0] = false, nil, nil, nil
    CL.newChunks, CL.newN, CL.warned = {}, 0, {}
    opts.ClearedAuto, opts.ClearedAutoPct = true, 90
    fire("OnGameStart")
    ticks(30)
    nowMs = nowMs + CL.HOME_SAVE_MS + CL.RETRY_MS
    ticks(30)
    for i = #writes, 1, -1 do writes[i] = nil end
    return CL.slots[0]
end
local function reload()
    CL.slots[0] = nil
    return CL.slot(0)
end
local function countLines(text)
    local n = 1
    for _ in text:gmatch("\n") do n = n + 1 end
    return n
end
-- 一棟 w×h、裡面有 n 個容器的一般房子
local function homeAt(x, y, w, h, n)
    local def, list, hs = building(x, y, w, h), {}, {}
    for k = 1, n do
        hs[k] = square(x + k, y, 0, def)
        list[k] = container("cab" .. k, 2, false)
        object(hs[k], "IsoObject", { list[k] })
    end
    if n == 0 then hs[1] = square(x, y, 0, def) end
    room(def, hs)
    loadChunks(x, y, w, h, true)
    return def, list
end
do
    local s = fresh()
    local h = s.homes
    check(h.count == 0 and not h.head and files[PATHH] == nil, "H1 沒有民宅就沒有檔")
    local a, ac = homeAt(10000, 10000, 10, 10, 4)
    local poiRev, dataRev = CL.poiRev, Core.clearedDataRevision()
    p0.def = a
    ticks(33)
    local m = h.marks[1]
    check(h.count == 1 and m.home and m.n == 4 and CL.code(0, m) == 1, "H2 走進民宅：去過、掃到 4 個容器")
    check(CL.poiRev == poiRev and Core.clearedDataRevision() == dataRev, "H2b 民宅不動資源點圖標與搜尋清單的版本")
    check(files[PATHH] == nil, "H3 先不寫檔（等 " .. CL.HOME_SAVE_MS .. " 毫秒，併成一行）")
    open({ ac[1], ac[2] })
    eq(CL.code(0, m), 5, "H4 翻過 2/4＝翻過一部分")
    nowMs = nowMs + CL.HOME_SAVE_MS
    ticks(30)
    check(files[PATHH] and countLines(files[PATHH]) == 2 and files[PATHH]:find("^MMCLRHOMES\t1\t0\nH\t10000\t10000\t10\t10\t"),
        "H5 去過＋翻過併成一行寫出")
    check(#writes == 1 and writes[1].append, "H5b 只在檔尾接寫、不重寫整份")
    open({ ac[3], ac[4] })
    check(m.ch > 0 and m.cs == "a", "H6 民宅一樣自動標已清空")
    nowMs = nowMs + CL.HOME_SAVE_MS
    ticks(30)
    check(countLines(files[PATHH]) == 3 and #writes == 2 and #writes[2].text < 120, "H7 再改只多接一行（" .. #writes[2].text .. " 位元組）")
    s = reload()
    local back = CL.findIn(s.homes, m)
    check(s.homes.count == 1 and back.ch == m.ch and back.cs == "a" and back.n == 4 and back.home == true,
        "H8 讀回來以最後一行為準")
    -- 資源點那本照舊、兩本互不影響
    check(s.store.count == 0 and files[PATH0] and not files[PATH0]:find("10000"), "H9 民宅不進資源點的帳號檔")
    -- 忘記這裡、再走進去
    p0.def = nil
    ticks(30)
    Core.clearedForget(0, { x = 10000, y = 10000, w = 10, h = 10 })
    eq(CL.code(0, back), nil, "H10 忘記這裡")
    CL.saveDue(s)
    check(files[PATHH]:find("\nD\t10000,10000,10,10\t%.$"), "H10b 忘記寫成一行 D")
    s = reload()
    eq(s.homes.count, 0, "H10c 讀回來也沒有")
    p0.def = a
    ticks(33)
    Core.clearedForget(0, s.cur)
    p0.def = nil
    ticks(30)
    p0.def = a
    ticks(33)
    CL.saveDue(s)
    s = reload()
    check(s.homes.count == 1 and s.homes.marks[1].vh > 0, "H11 同一批裡忘記又走進去：後面那行為準")
    -- 沒有半個容器的房子：掃完就算翻完；自動標記關著就只算去過
    local shed = homeAt(10100, 10000, 5, 5, 0)
    p0.def = shed
    ticks(33)
    eq(CL.code(0, s.cur), 2, "H12 沒有容器的房子掃過就是翻完")
    opts.ClearedAuto = false
    p0.def = homeAt(10120, 10000, 5, 5, 0)
    ticks(33)
    eq(CL.code(0, s.cur), 1, "H12b 自動標記關：只算去過")
    opts.ClearedAuto = true
    -- 玩家自己蓋的房子不記
    local own = homeAt(10140, 10000, 5, 5, 1)
    own.user = true
    p0.def = own
    ticks(33)
    check(s.cur == nil and CL.find(s, CL.defBox(own)) == nil, "H13 玩家自己蓋的不記")
    p0.def = nil
    ticks(33)
end
do -- 檔案壞掉的各種情況
    local s = fresh()
    for k = 1, 3 do
        p0.def = homeAt(11000 + k * 20, 11000, 8, 8, 2)
        ticks(33)
    end
    CL.saveDue(s)
    local good = files[PATHH]
    eq(countLines(good), 4, "H20 前提：檔頭＋3 棟")
    -- 寫到一半斷電：只丟最後那行，之後照樣接得下去
    files[PATHH] = good:sub(1, -8)
    s = reload()
    check(s.homes.count == 2 and not s.homes.readOnly, "H21 最後一行寫到一半：只丟那一棟")
    check(countLines(files[PATHH]) == 3 and files[PATHH]:find("^MMCLRHOMES\t1\t2\n") and files[BAKH] == files[PATHH],
        "H21b 讀檔時整理成乾淨的一份並留備份")
    p0.def = nil
    ticks(33)
    p0.def = homeAt(11200, 11000, 8, 8, 2)
    ticks(33)
    CL.saveDue(s)
    s = reload()
    eq(s.homes.count, 3, "H21c 整理後接著記")
    -- 整理寫到一半（棟數比檔頭少）：備份補回來
    local full = files[PATHH]
    files[BAKH] = full
    files[PATHH] = "MMCLRHOMES\t1\t3\n" .. full:match("\n(H[^\n]+)")
    s = reload()
    check(s.homes.count == 3 and not s.homes.readOnly, "H22 整份重寫到一半：從備份補回全部")
    -- 主檔不見了、備份在
    files[PATHH] = nil
    s = reload()
    check(s.homes.count == 3 and files[PATHH] ~= nil, "H23 主檔不見：用備份、把主檔寫回來")
    -- 主檔是別的東西
    files[PATHH] = "junk"
    s = reload()
    check(s.homes.count == 3 and files[PATHH]:find("^MMCLRHOMES"), "H24 檔頭壞了：用備份")
    -- 檔頭壞了、後面的行是好的：備份之後才接的那幾棟也要留著
    p0.def = nil
    ticks(33)
    p0.def = homeAt(11250, 11000, 8, 8, 2)
    ticks(33)
    CL.saveDue(s)
    p0.def = nil
    ticks(33)
    CL.saveDue(s)
    files[PATHH] = "junk" .. files[PATHH]:sub(5)
    s = reload()
    check(s.homes.count == 4 and files[PATHH]:find("^MMCLRHOMES\t1\t4\n"), "H24b 只有檔頭壞掉：備份加上後來接的行")
    CL.remove(s, CL.findIn(s.homes, { x = 11250, y = 11000, w = 8, h = 8 }, true))
    CL.tidyHomes(s.homes)
    -- 救回來時磁碟寫不進去：唯一一份好的備份不能先動
    full = files[PATHH]
    files[PATHH] = "MMCLRHOMES\t1\t3\n" .. full:match("\n(H[^\n]+)")
    diskFull = true
    s = reload()
    diskFull = false
    check(files[BAKH] == full and s.homes.count == 3 and s.homes.tidy, "H24c 補主檔失敗：備份原封不動、資料還在")
    nowMs = nowMs + CL.RETRY_MS
    ticks(30)
    s = reload()
    check(s.homes.count == 3 and files[PATHH]:find("^MMCLRHOMES\t1\t3\n") and files[BAKH] == files[PATHH], "H24d 之後補寫成功")
    -- 遊戲開著時檔案被刪掉：不能只接一行（沒有檔頭），整份重寫
    files[PATHH] = nil
    CL.dirty(s, s.homes.marks[1])
    CL.saveHomes(s.homes)
    check(files[PATHH]:find("^MMCLRHOMES\t1\t3\n") and countLines(files[PATHH]) == 4, "H24e 遊戲中檔案不見：整份重寫、帶檔頭")
    -- 遊戲開著時被換成較新版本（檔頭欄位再多也認得出版本）：停手
    local newer = "MMCLRHOMES\t2" .. string.rep("\tx", 40) .. "\nZ\tfuture"
    files[PATHH] = newer
    CL.dirty(s, s.homes.marks[1])
    CL.saveHomes(s.homes)
    check(files[PATHH] == newer and s.homes.readOnly, "H24f 遊戲中被換成較新版本的檔：不動它")
    s = reload()
    check(files[PATHH] == newer and s.homes.readOnly, "H24g 重新讀到較新版本：只讀")
    files[PATHH] = full
    s = reload()
    -- 較新版本：只讀，不覆寫；備份也不碰
    local keep = files[BAKH]
    files[PATHH] = "MMCLRHOMES\t9\t1\nH\tfuture\t."
    s = reload()
    p0.def = nil
    ticks(33)
    p0.def = homeAt(11300, 11000, 8, 8, 2)
    ticks(33)
    CL.saveDue(s)
    check(s.homes.readOnly and files[PATHH] == "MMCLRHOMES\t9\t1\nH\tfuture\t." and files[BAKH] == keep,
        "H25 較新版本的檔：只讀，主檔與備份都不動")
    -- 打不開：畫面用備份，但不寫
    files[PATHH] = full
    unreadable[PATHH] = true
    s = reload()
    check(s.homes.count == 3 and s.homes.readOnly, "H26 主檔打不開：用備份顯示、不寫")
    unreadable[PATHH] = nil
    s = reload()
    -- 磁碟滿：接寫沒有真的寫進去，下次整份重寫
    p0.def = nil
    ticks(33)
    p0.def = homeAt(11400, 11000, 8, 8, 2)
    ticks(33)
    diskFull = true
    check(CL.saveHomes(s.homes) == false and s.homes.tidy and s.homes.dirtyAt ~= nil, "H27 磁碟寫不進去：留著重寫")
    diskFull = false
    local count = s.homes.count
    nowMs = nowMs + CL.RETRY_MS
    ticks(30)
    s = reload()
    eq(s.homes.count, count, "H27b 之後補寫成功，一棟不少")
    -- 改了很多次：讀檔時整理掉重複的行
    local m = s.homes.marks[1]
    for k = 1, 510 + 2 * count do
        m.i = k
        CL.dirty(s, m)
        CL.saveHomes(s.homes)
    end
    check(countLines(files[PATHH]) > 500, "H28 前提：接了 500 多行")
    s = reload()
    check(s.homes.count == count and countLines(files[PATHH]) == count + 1, "H28b 讀檔時整理成一棟一行")
end
do -- 多人：民宅不上傳、重置靠走進去看
    local s = fresh()
    client = true
    local a, ac = homeAt(12000, 12000, 10, 10, 4)
    p0.def = a
    ticks(33)
    local m = s.cur
    open({ ac[1] })
    CL.searched(s, m, { "0,0,0,x" }, 1, true)
    Core.clearedSet(0, m, true)
    Core.clearedSet(0, m, false)
    check(m.u == nil and not s.upload and not next(s.drops), "H30 翻、拿、清空、取消：都不上傳")
    Core.clearedForget(0, m)
    check(not next(s.drops) and not s.upload, "H30b 忘記民宅：不送伺服器")
    -- 拿過東西、之後走進去一個被拿過的都不剩、東西變多＝補過貨（多人的被拿過數偏低，只看變少會漏）
    p0.def = nil
    ticks(33)
    p0.def = a
    ticks(33)
    m = s.cur
    opts.ClearedAuto = false
    local function enter(t, s0, l0, i0, l1, i1)
        m.rh, m.ch, m.cs, m.n, m.s, m.t, m.l, m.i, m.keys, m.kn = 0, 0, "-", 4, s0, t, l0, i0, nil, nil
        CL.finish({ mark = m, slot = s, pn = 0, phase = "enter", full = true, n = 4, l = l1, i = i1, t = t, seen = {} })
        return m.rh > 0
    end
    check(enter(1, 2, 0, 5, 0, 30), "H31 拿過、沒有半個被拿過的、東西變多：已刷新")
    check(not enter(1, 2, 0, 5, 1, 30), "H31b 還有被拿過的：不是重置")
    check(not enter(1, 2, 0, 5, 0, 5), "H31c 東西沒變多：不是")
    check(not enter(0, 2, 0, 5, 0, 30) and m.s == 0, "H31d 沒拿過：不標已刷新，只把翻過進度歸零")
    check(enter(0, 2, 3, 5, 1, 30), "H31e 被拿過的變少、東西變多：照原規則已刷新")
    opts.ClearedAuto = true
    client = false
end
do -- 單機重置、上限、同一處的資源點與民宅、格子索引
    local s = fresh()
    p0.def = homeAt(13000, 13000, 10, 10, 4)
    ticks(33)
    local m = s.cur
    m.s = 2
    fire("LoadChunk", chunkAt(13000, 13000, true))
    check(m.rh > 0 and m.s == 0 and CL.code(0, m) == 4, "H40 單機：重新生成的 chunk 碰到民宅＝已刷新")
    -- 地下酒吧（資源點）和上面的民宅外框不同：兩筆；外框完全一樣（之後改分類）：當同一棟
    local bar = building(13100, 13100, 12, 12)
    poiDefs[bar.id] = true
    local up = building(13101, 13101, 11, 10)
    p0.def = bar
    ticks(33)
    p0.def = up
    ticks(33)
    check(s.store.count == 1 and s.homes.count == 2, "H41 上下疊著的資源點和民宅各記一筆")
    local out, codes = {}, {}
    local n = CL.inRect(0, 13090, 13090, 13120, 13120, out, codes, nil)
    check(n == 1 and out[1] == s.store.marks[1], "H41b 上色時同一處只畫資源點那筆")
    -- 分類後來改過：原本記在會上傳的那本、現在是民宅。走進去就整筆搬過去，伺服器上的副本也刪掉
    client = true
    local stale = CL.add(s, { x = 13200, y = 13100, w = 12, h = 12 })
    stale.vh, stale.s, stale.t, stale.n = 7, 3, 1, 9
    local moved = { x = 13200, y = 13100, w = 12, h = 12, home = true }
    check(CL.find(s, moved) == stale and CL.at(0, 13205, 13105, nil) == stale, "H41c 前提：還沒走進去時照樣顯示原來那筆")
    p0.def = building(13200, 13100, 12, 12)
    ticks(33)
    check(s.cur ~= stale and s.cur.home and s.cur.t == 1 and s.store.count == 1 and s.homes.count == 3
        and s.cur.u == nil and s.drops["13200,13100,12,12"] == true, "H41c 進度留著、搬到不上傳的那本、撤掉伺服器副本")
    s.drops, s.upload = {}, nil
    CL.searched(s, s.cur, { "0,0,0,x" }, 1, true)
    check(not s.upload and s.cur.u == nil, "H41d 搬過去之後翻、拿：都不上傳")
    -- 反過來：民宅變成資源點
    local shop = building(13300, 13100, 12, 12)
    local was = CL.add(s, { x = 13300, y = 13100, w = 12, h = 12, home = true })
    was.vh, was.ch, was.cs = 7, 8, "m"
    poiDefs[shop.id] = true
    check(Core.clearedSet(0, CL.defBox(shop), true) and s.store.count == 2 and s.homes.count == 3, "H41e 標記時也搬")
    check(CL.findIn(s.store, was, true).ch == 8 and CL.findIn(s.store, was, true).home == nil, "H41e2 原本的已清空留著")
    -- 資源點在地下、圖標的外框是整棟，和上面的民宅一樣：從圖標標的那筆是資源點的，走進民宅不搬走、不收回分享
    local icon = { x = 13400, y = 13100, w = 12, h = 12 }
    icons[1], icons[2] = { x = 13395, y = 13095, w = 30, h = 30 }, icon
    s.drops = {}
    Core.clearedSet(0, icon, true)
    local byIcon = CL.findIn(s.store, icon, true)
    p0.def = building(13400, 13100, 12, 12)
    ticks(33)
    local house = s.cur
    check(house.home and house.ch == 0 and house.vh > 0 and CL.findIn(s.store, icon, true) == byIcon and byIcon.ch > 0
        and s.drops["13400,13100,12,12"] == nil, "H41f 圖標標的留在會分享的那本，民宅另記一筆")
    n = CL.inRect(0, 13390, 13090, 13425, 13125, out, codes, nil)
    check(n == 1 and out[1] == byIcon and codes[1] == 2 and CL.at(0, 13405, 13105, nil) == byIcon,
        "H41f2 上色與提示都只算資源點那筆")
    Core.clearedForget(0, icon)
    check(CL.code(0, icon) == nil and CL.at(0, 13405, 13105, nil) == house, "H41g 民宅的狀態不會顯示在地下酒吧的圖標上")
    check(not Core.clearedForget(0, icon) and CL.findIn(s.homes, house, true) == house, "H41g2 對圖標忘記：不動民宅那筆")
    CL.remove(s, house)
    client = false
    s.drops, s.upload = {}, nil
    CL.remove(s, CL.findIn(s.store, was, true))
    CL.remove(s, CL.findIn(s.homes, moved, true))
    -- 上限 10,000：滿了先刪最舊的「只有去過」
    local h = s.homes
    p0.def = nil
    ticks(33)
    local t0 = os.clock()
    while h.count < C.MAX_HOMES do
        local k = h.count
        local x = CL.add(s, { x = 20000 + k % 100 * 30, y = 20000 + math.floor(k / 100) * 30, w = 12, h = 9, home = true })
        x.vh = 1000 + k
        CL.dirty(s, x)
    end
    m.vh = 1
    m.s = 1 -- 有進度的不刪
    local oldest = nil
    for i = 1, h.count do
        local x = h.marks[i]
        if not C.progress(x) and (not oldest or x.vh < oldest.vh) then oldest = x end
    end
    local added = CL.add(s, { x = 90000, y = 90000, w = 5, h = 5, home = true })
    CL.dirty(s, added)
    check(added and h.count == C.MAX_HOMES and oldest.dead and not m.dead, "H42 滿 10,000 棟：刪最舊的只有去過")
    CL.saveDue(s)
    s = reload()
    check(s.homes.count == C.MAX_HOMES and CL.findIn(s.homes, added) and not CL.findIn(s.homes, oldest),
        "H42b 10,000 棟存檔再讀回一致（" .. string.format("%.2f", os.clock() - t0) .. " 秒）")
    -- 索引：增刪之後查到的和逐筆掃一樣
    h = s.homes
    CL.cells(h)
    local seed = 7
    local function rnd(n2)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % n2
    end
    for _ = 1, 300 do CL.remove(s, h.marks[1 + rnd(h.count)]) end
    for k = 1, 300 do CL.add(s, { x = 20000 + rnd(3000), y = 20000 + rnd(3000), w = 5 + rnd(200), h = 5 + rnd(90), home = true }) end
    local bad = 0
    for _ = 1, 400 do
        local x, y = 20000 + rnd(3200), 20000 + rnd(3200)
        local want = nil
        for i = 1, h.count do
            local e = h.marks[i]
            if x >= e.x and x < e.x + e.w and y >= e.y and y < e.y + e.h and (not want or e.w * e.h < want.w * want.h) then
                want = e
            end
        end
        local got = CL.at(0, x, y, nil)
        if (got and got.w * got.h) ~= (want and want.w * want.h) then bad = bad + 1 end
    end
    eq(bad, 0, "H43 增刪 600 次之後，依座標查到的和逐筆掃一致")
end
do -- 識別碼到 Lua 失去精度：隔壁的資源點和民宅數字一樣，照樣分得出來（兩種先後都走一遍）
    local s = fresh()
    defId = defId + defId % 2 -- 下兩棟＝(偶, 奇)，getID() 同一個數字
    defId = defId + 1
    local shop, home = building(13500, 13000, 9, 9), building(13520, 13000, 9, 9)
    poiDefs[shop.id] = true
    check(shop:getID() == home:getID(), "H50 前提：兩棟的 getID() 一樣")
    for _, order in ipairs({ { shop, home }, { home, shop } }) do
        s = fresh()
        CL.poiCache = {}
        for _, d in ipairs(order) do
            p0.def = d
            ticks(33)
        end
        check(s.store.count == 1 and s.store.marks[1].x == 13500 and s.homes.count == 1 and s.homes.marks[1].x == 13520,
            "H50 換到隔壁那棟認得出來，各記各的")
    end
end
do -- 同一格上下疊兩個一樣的箱子：分開算；翻過之後搬走的不再算
    local s = fresh()
    opts.ClearedAuto = false
    local d = building(13600, 13000, 8, 8)
    local a, b, c = container("crate", 1, false), container("crate", 1, false), container("crate", 1, false)
    local sq1, sq2 = square(13601, 13001, 0, d), square(13603, 13001, 0, d)
    object(sq1, "IsoObject", { a })
    object(sq1, "IsoObject", { b })
    object(sq2, "IsoObject", { c })
    room(d, { sq1, sq2 })
    loadChunks(13600, 13000, 8, 8, true)
    p0.def = d
    ticks(33)
    local m = s.cur
    eq(m.n, 3, "D1 同一格兩個同類型的箱子算兩個")
    open({ a })
    eq(m.s, 1, "D2 只開一個：1")
    check(m.keys["1,1,0,crate"] and not m.keys["1,1,0,crate-2"], "D2b 第一個的鍵和舊版一樣")
    open({ b, c })
    eq(m.s, 3, "D3 三個都開過")
    CL.save(s)
    CL.saveHomes(s.homes)
    s = reload()
    m = s.homes.marks[1]
    check(m.s == 3 and m.kn == 3 and m.keys["1,1,0,crate-2"], "D4 存檔讀回一致")
    p0.def = nil
    ticks(33)
    -- 搬走兩個翻過的、剩一個：另外新放的還沒翻
    table.remove(sq1.objs, 2)
    table.remove(sq2.objs, 1)
    object(sq2, "IsoObject", { container("shelf", 1, false) })
    p0.def = d
    ticks(33)
    check(s.cur == m and m.n == 2 and m.s == 1 and m.kn == 1, "D5 翻過的搬走就不算：2 個裡翻過 1 個（得 " .. m.s .. "/" .. m.n .. "）")
    table.remove(sq1.objs, 1)
    p0.def = nil
    ticks(33)
    check(m.s == 0 and m.keys == nil and CL.code(0, m) == 1, "D6 翻過的全搬走：變回去過")
    opts.ClearedAuto = true
end
do -- 狀態改變只補那一棟；累積太多才整份重建
    local s = fresh()
    Core.clearedPatches()
    local icon0 = Core.clearedIconRevision(false)
    local one = CL.add(s, { x = 14000, y = 14000, w = 9, h = 9 })
    CL.bump(one)
    local list, n = Core.clearedPatches()
    check(n == 1 and list[1] == one and Core.clearedIconRevision(false) == icon0, "P1 一棟變了：只給那一棟，整份不重建")
    check(select(2, Core.clearedPatches()) == 0, "P1b 取走就清空")
    for _ = 1, CL.PATCH_MAX + 1 do CL.bump(one) end
    check(Core.clearedIconRevision(false) ~= icon0, "P2 一次累積超過 " .. CL.PATCH_MAX .. " 棟：整份重建")
    Core.clearedPatches()
    local poi0 = Core.clearedIconRevision(true)
    local rev = Core.clearedRevision()
    for _ = 1, CL.PATCH_MAX + 1 do CL.bump(CL.add(s, { x = 14100, y = 14100, w = 9, h = 9, home = true })) end
    check(Core.clearedIconRevision(true) == poi0, "P3 「只顯示去過的資源點」：民宅變了不必重建")
    check(select(2, Core.clearedPatches()) == 0 and Core.clearedIconRevision(false) ~= CL.rev
        and Core.clearedRevision() == rev + CL.PATCH_MAX + 1, "P3a 民宅沒有圖標：只重畫顏色，不佔補圖標的名額")
    CL.bump(one)
    check(Core.clearedIconRevision(true) ~= poi0, "P3b 資源點變了要重建")
end
do -- 含座標、範圍查詢：自己、隊友
    local s = fresh()
    local big, small = CL.add(s, { x = 15000, y = 15000, w = 40, h = 40 }), CL.add(s, { x = 15010, y = 15010, w = 6, h = 6, home = true })
    big.vh, small.vh = 5, 5
    check(CL.at(0, 15012, 15012, nil) == small and CL.at(0, 15001, 15001, nil) == big and CL.at(0, 15040, 15040, nil) == nil,
        "Q1 指到的那棟：最小的優先，外框半開")
    local function mark(x, y, ch)
        local t = C.newMark(x, y, 10, 10)
        t.ch, t.cs, t.s, t.t = ch, ch > 0 and "m" or "-", 1, 1
        return t
    end
    local shared, part, mine = mark(15100, 15000, 9), mark(15120, 15000, 0), mark(15000, 15000, 9)
    mine.w, mine.h = 40, 40
    CL.team[0] = { n = 4, list = { { a = "bob", m = part }, { a = "bob", m = shared }, { a = "amy", m = mark(15100, 15000, 8) },
        { a = "bob", m = mine } } }
    local slack
    local function inside(fr)
        local out, codes, got, n = {}, {}, {}, nil
        n, slack = CL.inRect(0, 14990, 14990, 15200, 15100, out, codes, fr)
        for i = 1, n do got[#got + 1] = string.format("%d:%d", out[i].x, codes[i]) end
        return table.concat(got, " ")
    end
    eq(inside(nil), "15000:3 15010:1 15100:3", "Q2 範圍內：自己去過而隊友清空＝3、民宅 1、隊友清空的一棟只算一次、隊友翻一部分的不畫")
    check(CL.at(0, 15105, 15005, nil) == shared and CL.at(0, 15125, 15005, nil) == nil, "Q3 隊友：只認已清空的")
    -- 伺服器限制資源點顯示距離：太遠的隊友資料當作沒有，自己的狀態照樣有
    local far, near = { pdist2 = 50 * 50, ppx = 14900, ppy = 15000 }, { pdist2 = 50 * 50, ppx = 15060, ppy = 15000 }
    eq(inside(far), "15000:1 15010:1", "Q4 隊友清空的那兩棟太遠：自己去過的照自己的狀態、另一棟不出現")
    eq(slack, 50, "Q4b 再走 50 格就會換一批")
    eq(inside(near), "15000:3 15010:1 15100:3", "Q4c 走近了：和沒有限制時一樣")
    check(CL.at(0, 15105, 15005, far) == nil and CL.at(0, 15105, 15005, near) == shared, "Q4d 指到的那棟也照距離")
    -- 自己去過的民宅、隊友清空了它的地下酒吧（圖標外框和民宅一樣）
    local above = CL.add(s, { x = 15100, y = 15000, w = 10, h = 10, home = true })
    above.vh = 5
    eq(inside(nil), "15000:3 15010:1 15100:3", "Q4f 疊著隊友清空的資源點：只畫隊友那筆，不重疊兩塊")
    check(CL.at(0, 15105, 15005, nil) == shared, "Q4f2 提示也說隊友那筆")
    eq(inside(far), "15000:1 15010:1 15100:1", "Q4f3 隊友那筆太遠看不到：照自己去過的畫")
    check(CL.at(0, 15105, 15005, far) == above, "Q4f4 提示一樣")
    CL.remove(s, above)
    -- 代碼沿用到下次 CL.bump；限制顯示距離時每次都算（上面 far／near 交替就是）
    local lookups, findTeam = 0, CL.findTeam
    function CL.findTeam(...)
        lookups = lookups + 1
        return findTeam(...)
    end
    CL.bump(big)
    inside(nil)
    local first = lookups
    eq(inside(nil), "15000:3 15010:1 15100:3", "Q4g 狀態沒變再查一次：結果一樣")
    check(first > 0 and lookups - first < first, "Q4g2 自己的那幾棟不再重算（" .. first .. " -> " .. lookups - first .. "）")
    big.ch = 6
    CL.bump(big)
    eq(inside(nil), "15000:2 15010:1 15100:3", "Q4h 狀態一變就重算")
    big.ch = 0
    CL.bump(big)
    CL.findTeam = findTeam
    local oldWorld = getWorld
    function getWorld() return { getMetaGrid = function() return { getBuildingAt = function() return nil end } end } end
    local tip = CL.UI.markText(0, big, 15001, 15001, far)
    check(tip and not tip:find("bob", 1, true) and CL.UI.markText(0, big, 15001, 15001, near):find("bob", 1, true),
        "Q4e 提示：太遠時只說自己的，不說隊友是誰")
    check(CL.UI.markText(0, shared, 15105, 15005, far) == nil, "Q4f 只有隊友的資料、又太遠：沒有提示")
    getWorld = oldWorld
    CL.team[0] = nil
end
do -- 範圍查詢：查索引和從頭看一遍，結果都和逐筆比一樣（一筆一次）
    local s = fresh()
    local seed = 5
    local function rnd(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % n
    end
    for _ = 1, 600 do
        CL.add(s, { x = 30000 + rnd(2000), y = 30000 + rnd(2000), w = 4 + rnd(150), h = 4 + rnd(90), home = true })
    end
    local bad, grid, h = 0, 0, s.homes
    for _ = 1, 300 do
        local x1, y1, size = 29900 + rnd(2100), 29900 + rnd(2100), 20 + rnd(1800)
        local x2, y2, got, want = x1 + size, y1 + size * 0.6, {}, 0
        if (size / CL.GRID) ^ 2 < h.count then grid = grid + 1 end
        CL.each(h, x1, y1, x2, y2, function(m) got[m] = (got[m] or 0) + 1 end)
        for i = 1, h.count do
            local m = h.marks[i]
            local hit = m.x < x2 and m.x + m.w > x1 and m.y < y2 and m.y + m.h > y1
            if got[m] ~= (hit and 1 or nil) then bad = bad + 1 end
            if hit then want = want + 1 end
        end
    end
    check(bad == 0 and grid > 50 and grid < 300, "Q5 300 個亂數範圍、600 棟：不漏、不重複（" .. grid .. " 個走索引）")
end
do -- 救主檔時第二次讀不到：不能拿只有備份的內容蓋掉主檔（後來才接的那幾棟只在主檔裡）
    local s = fresh()
    for k = 1, 3 do
        p0.def = homeAt(11000 + k * 20, 11000, 8, 8, 2)
        ticks(33)
    end
    CL.tidyHomes(s.homes)
    p0.def = homeAt(11100, 11000, 8, 8, 2)
    ticks(33)
    CL.saveDue(s)
    p0.def = nil
    files[PATHH] = "junk" .. files[PATHH]:sub(5)
    files[PATHH] = "MMCLRHOMES\t1\t9\n" .. files[PATHH]:match("\n(.*)")
    local main, bak, Codec, reads = files[PATHH], files[BAKH], MinidoracatMiniMapRoadCodec, 0
    local readLines = Codec.readLines
    Codec.readLines = function(p)
        if p == PATHH then reads = reads + 1 end
        if reads == 2 and p == PATHH then return nil end
        return readLines(p)
    end
    s = reload()
    Codec.readLines = readLines
    check(reads == 2 and s.homes.readOnly and files[PATHH] == main and files[BAKH] == bak, "H24f 第二次讀不到：這次只讀，兩份檔都不動")
    s = reload()
    check(s.homes.count == 4 and not s.homes.readOnly, "H24g 下次讀得到就四棟都在")
end
do -- 分類改過、整筆搬到另一本（CL.own）：新的那本寫進檔案了才拿掉舊的，隨時當掉都不會兩本都沒有
    local s = fresh()
    local function at(book, x) return CL.findIn(book, { x = x, y = 13100, w = 12, h = 12 }, true) end
    local function stale(x) -- 0.66.0 誤記成資源點、已清空的民宅，已經在檔案裡
        local m = CL.add(s, { x = x, y = 13100, w = 12, h = 12 })
        m.vh, m.ch, m.cs = 7, 8, "m"
        CL.save(s)
        p0.def = building(x, 13100, 12, 12)
        ticks(12)
    end
    stale(14000)
    nowMs = nowMs + CL.SAVE_DELAY_MS + 100
    ticks(10)
    s = reload()
    check(at(s.homes, 14000) and at(s.homes, 14000).ch == 8 and not at(s.store, 14000), "H42 資源點檔重寫過、民宅檔還沒到期就當掉：進度在")
    p0.def = nil
    ticks(33)
    stale(14100)
    s = reload()
    check(at(s.homes, 14100) and at(s.store, 14100), "H42b 前提：剛搬完就當掉，兩本都有")
    p0.def = nil
    ticks(33)
    p0.def = building(14100, 13100, 12, 12)
    ticks(33)
    check(at(s.homes, 14100).ch == 8 and not at(s.store, 14100), "H42c 再走進去就清掉舊的那筆")
    p0.def = nil
    ticks(33)
    -- 該放的那本裡是同一處的另一層（外框不同）：不是從舊的搬來的，舊的不能刪
    local above = CL.add(s, { x = 14301, y = 13101, w = 11, h = 10, home = true })
    above.vh = 5
    stale(14300)
    check(s.cur == above and at(s.store, 14300) and at(s.store, 14300).ch == 8, "H42e 另一層有自己的紀錄：舊的進度不能跟著消失")
    p0.def = nil
    ticks(33)
    CL.add(s, { x = 14400, y = 13100, w = 12, h = 12, home = true }).vh = 5
    stale(14400)
    check(at(s.homes, 14400).ch == 8 and at(s.homes, 14400).vh > 7 and not at(s.store, 14400),
        "H42f 兩本都有、這本的只有去過：接手舊的進度才刪")
    p0.def = nil
    ticks(33)
    local part = CL.add(s, { x = 14500, y = 13100, w = 12, h = 12, home = true })
    part.vh, part.s = 5, 1
    stale(14500)
    check(at(s.homes, 14500).ch == 8 and at(s.homes, 14500).cs == "m" and not at(s.store, 14500),
        "H42g 兩本都有、這本翻過一部分：已清空也留著")
    p0.def = nil
    ticks(33)
    s.homes.readOnly = true
    stale(14200)
    CL.flush()
    s = reload()
    check(at(s.store, 14200) and at(s.store, 14200).ch == 8, "H42d 民宅檔只讀：原本那筆留著")
    p0.def = nil
    ticks(33)
end
do -- 地圖右鍵、沒點在圖標上：這張地圖有替房子上色才回那一棟與稱呼
    local s, inner, shown = fresh(), {}, true
    local home, shop, own = building(16000, 16000, 12, 12), building(16020, 16000, 12, 12), building(16040, 16000, 12, 12)
    local defs = { home, shop, own }
    for x = 16060, 16100, 20 do defs[#defs + 1] = building(x, 16000, 12, 12) end
    poiDefs[shop.id], own.user = true, true
    local oldWorld = getWorld
    function getWorld() -- 外框最後兩排沒有房間（院子）
        local w = oldWorld()
        w.getMetaGrid = function() return { getBuildingAt = function(_, x, y)
            for _, d in ipairs(defs) do
                if x >= d.x and x < d.x + d.w and y >= d.y and y < d.y + d.h - 2 then return d end
            end
        end } end
        return w
    end
    local frame = {}
    Core.tintShown = function(el) return el == inner and shown end
    Core.zoneFrame = function() return frame end
    local box, called = Core.clearedBuildingAt(0, inner, 16005.5, 16005.5)
    check(box and box.x == 16000 and box.home == true and called == "UI_MinidoracatMiniMap_ClearedMenuHere", "R1 一般房子")
    box, called = Core.clearedBuildingAt(0, inner, 16025.5, 16005.5)
    check(box and box.x == 16020 and box.home == nil and called == "UI_MinidoracatMiniMap_ClearedMenuOf(Cat_pharmacy)",
        "R2 資源點寫類別名")
    check(Core.clearedBuildingAt(0, inner, 16045.5, 16005.5) == nil, "R3 玩家自己蓋的不列")
    check(Core.clearedBuildingAt(0, inner, 16005.5, 16011.5) == nil, "R4 院子、那棟沒有標記：不列")
    CL.add(s, { x = 16000, y = 16000, w = 12, h = 12, home = true })
    box, called = Core.clearedBuildingAt(0, inner, 16005.5, 16011.5)
    check(box and box.x == 16000 and box.home == true and called == "UI_MinidoracatMiniMap_ClearedMenuHere",
        "R5 院子、那棟有標記：找得到是哪一棟")
    shown = false
    check(Core.clearedBuildingAt(0, inner, 16005.5, 16005.5) == nil, "R6 這張地圖沒上色就不列")
    shown = true
    frame = { pdist2 = 100 * 100, ppx = 15000, ppy = 16000 }
    box, called = Core.clearedBuildingAt(0, inner, 16025.5, 16005.5)
    check(box and called == "UI_MinidoracatMiniMap_ClearedMenuHere", "R7 伺服器限制顯示距離、太遠又沒去過：不說是哪種資源點")
    CL.add(s, { x = 16020, y = 16000, w = 12, h = 12 }).vh = 5
    box, called = Core.clearedBuildingAt(0, inner, 16025.5, 16005.5)
    check(called == "UI_MinidoracatMiniMap_ClearedMenuOf(Cat_pharmacy)", "R7b 自己去過的照樣說")
    icons[1], icons[2] = { x = 16000, y = 16000, w = 12, h = 12 }, nil
    local byIcon = CL.add(s, icons[1])
    byIcon.ch, byIcon.cs = 9, "m"
    check(Core.clearedBuildingAt(0, inner, 16005.5, 16005.5) == byIcon,
        "R8 房子上畫的是圖標標的那筆：選單對著它做，不是另一本的")
    -- 0.66.0 誤記成資源點的民宅（那裡沒有圖標）：還沒走進去就從地圖標已清空，也要記在不上傳的那本
    frame, client = {}, true
    for k, how in ipairs({ "點在房間", "點在院子", "隊友分享來的", "查不到是哪一棟" }) do
        local was = { x = 16040 + 20 * k, y = 16000, w = 12, h = 12 }
        s.upload = nil
        if k ~= 3 then
            CL.add(s, was).vh = 5
        else
            local theirs = C.newMark(was.x, was.y, 12, 12)
            theirs.ch, theirs.cs = 9, "m"
            CL.team[0] = { n = 1, list = { { a = "bob", m = theirs } } }
        end
        box = Core.clearedBuildingAt(0, inner, was.x + 5.5, k == 2 and 16011.5 or 16005.5)
        Core.clearedSet(0, box, true)
        check(CL.code(0, box) == 2 and CL.findIn(s.homes, was, true) and not CL.findIn(s.store, was, true) and not s.upload,
            "R9 誤記的民宅照現在的分類標記，不傳給伺服器：" .. how)
    end
    CL.team[0], client = nil, false
    getWorld, Core.tintShown, Core.zoneFrame = oldWorld, nil, nil
end

print("cleared assertions " .. assertions .. ", failures " .. failures)
if failures > 0 then os.exit(1) end
