-- 迷霧回歸：執行主檔切片；known/visited 仿 WorldMapVisited 的 2-bit 狀態。
-- 防原始停霧、晚到局部快照、ANY-of 誤判、重連與停用後繼續揭露。
-- 唯一可以關迷霧的是玩家自己打開的「顯示整張地圖（單人）」：只改畫面、關掉恢復、每個存檔分開、多人無效。
-- 真 Java 的範圍／inflate／Kahlua bridge 另以隔離 JVM 冒煙，不把本模型當引擎實測。
local path = arg[1] or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap.lua"
local f = assert(io.open(path, "rb"))
local source = f:read("*a"):gsub("\r\n", "\n")
f:close()
local function section(name)
    return assert(source:match("%-%- test:" .. name .. ":start\n(.-)\n%-%- test:" .. name .. ":end"), name)
end
local compile = loadstring or load
local prefix = [=[
local client, failVisited = false, false
local messages, cells = {}, {}
local minCX, minCY, maxCX, maxCY = 5, -7, 7, 1
local dirty = 0
local function event()
    local handlers = {}
    return {
        Add = function(fn) handlers[#handlers + 1] = fn end,
        Remove = function(fn) for i, old in ipairs(handlers) do if old == fn then table.remove(handlers, i); return end end end,
        fire = function() local copy = {}; for i, fn in ipairs(handlers) do copy[i] = fn end; for _, fn in ipairs(copy) do fn() end end,
    }
end
local Events = { OnGameStart = event(), OnTickEvenPaused = event(), OnDisconnect = event(), OnMainMenuEnter = event() }
local SandboxVars = { Map = { MapAllKnown = false } }
local engineKnown = false
local mapOption = { getValue = function() return engineKnown end }
local sandbox = { getOptionByName = function(_, name) if name == "Map.MapAllKnown" then return mapOption end end }
local function getSandboxOptions() return sandbox end
local function isClient() return client end
local function log(message) messages[#messages + 1] = message end
local function getBoolOption(_, default) return default end
local grid = {
    getMinX = function() return minCX end, getMinY = function() return minCY end,
    getMaxX = function() return maxCX end, getMaxY = function() return maxCY end,
}
local world = { getMetaGrid = function() return grid end }
local function getWorld() return world end
local function width() return (maxCX - minCX + 1) * 8 end
local function height() return (maxCY - minCY + 1) * 8 end
local function resetCells()
    cells = {}; for i = 1, width() * height() do cells[i] = 0 end
    cells[2] = 3 -- 曾走過的 unit，補 known 不可清掉 visited。
end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function unit(v, minimum, count, isMax)
    local u = math.floor(clamp(v - minimum * 256, 0, count * 32 - 1) / 32)
    -- 42.20.4 coordToUnit 在除以 32 後才取 %32；刻意照原生而非理想化模型。
    if isMax and u % 32 == 0 then u = u - 1 end
    return u
end
local visited = {}
function visited:setKnownInSquares(x1, y1, x2, y2)
    local changed = false
    for y = unit(y1, minCY, height(), false), unit(y2, minCY, height(), true) do
        for x = unit(x1, minCX, width(), false), unit(x2, minCX, width(), true) do
            local i = y * width() + x + 1
            if cells[i] < 2 then cells[i] = cells[i] + 2; changed = true end
        end
    end
    if changed then dirty = dirty + 1 end
end
function visited:setKnownInCells(x1, y1, x2, y2)
    self:setKnownInSquares(x1 * 256, y1 * 256, (x2 + 1) * 256, (y2 + 1) * 256)
end
function visited:isKnown(x1, y1, x2, y2)
    local function index(v, minimum, count, isMax)
        local square = clamp(v - minimum * 256, 0, count * 32 - 1)
        local u = math.floor(square / 32)
        if isMax and square % 32 == 0 then u = u - 1 end
        return u
    end
    for y = index(y1 - 1, minCY, height(), false), index(y2 + 1, minCY, height(), true) do
        for x = index(x1 - 1, minCX, width(), false), index(x2 + 1, minCX, width(), true) do
            if cells[y * width() + x + 1] >= 2 then return true end
        end
    end
    return false
end
local WorldMapVisited = { getInstance = function()
    if failVisited then error("injected visited failure") end
    return visited
end }
local ISWorldMap = { initDataAndStyle = function(self) self.hideUnvisitedAreas = true end }
function ISWorldMap:setHideUnvisitedAreas(hide) -- 原版 ISWorldMap.lua:1122-1125
    self.hideUnvisitedAreas = hide
    self.mapAPI:setBoolean("HideUnvisited", hide)
end
local ISWorldMap_instance
local Core = {}
local save = {} -- 目前存檔的 global_mod_data（標籤 → 表）；換存檔＝換一張
local ModData = {
    get = function(tag) return save[tag] end,
    getOrCreate = function(tag) save[tag] = save[tag] or {}; return save[tag] end,
}
local miniMaps = {}
local function getPlayerMiniMap(pn) return miniMaps[pn] end
local function applyMiniMapPyramids() end
local function getDebug() return debugMode end
-- 重畫：frame＝遊戲格，drawn＝那張地圖最後一次被畫的格；繪圖執行緒最多落後三格（SpriteRenderer.pushFrameDown）
local frame, open = 0, {} -- open＝看得到的地圖
local function drawable(map)
    open[map], map.draws = true, true
    map.javaObject = { setDefaultDraw = function(_, v) map.draws = v end }
    function map:setBoolean(name, value)
        if name == "HideUnvisited" and not value and self[name] and self.drawn then
            assert(frame - self.drawn >= 3, "fog dropped while the render thread may still read it")
        end
        self[name] = value
    end
    return map
end
]=]
local suffix = [=[
local function newMiniMap()
    local map = drawable({ HideUnvisited = true })
    function map:getBoolean(name) return self[name] end
    applyToggleOptions(map)
    return map
end
local function newWorldMap()
    local map = drawable(setmetatable({}, { __index = ISWorldMap }))
    -- 原版 createChildren 先建好 mapAPI（ISWorldMap.lua:268），initDataAndStyle 才在 ShowWorldMap 跑
    -- data＝載入的向量檔；放回第一份時引擎重設視角（UIWorldMapV1.java:78-92）
    map.Features, map.data, map.dataCalls, map.x, map.y, map.zoom = true, { "forest", "roads", "addon" }, 0, 10500, 7800, 11.9
    map.layers = { { "Polygon", 100 }, { "Line", 113.5 }, { "Text", 0 }, { "Texture", 0 }, { "Pyramid", 0 } } -- 底圖蓋滿、向量層收起來
    local style = {}
    function style:getLayerCount() return #map.layers end
    function style:getLayerByIndex(i)
        local l = map.layers[i + 1]
        return { getTypeString = function() return l[1] end, getMinZoom = function() return l[2] end }
    end
    map.mapAPI = {
        setBoolean = function(_, name, value) map:setBoolean(name, value) end,
        getBoolean = function(_, name) return map[name] end,
        getStyleAPI = function() return style end,
        getDataCount = function() return #map.data end,
        getDataFileByIndex = function(_, i) return map.data[i + 1] end,
        addData = function(_, file)
            if #map.data == 0 then map.x, map.y, map.zoom = 0, 0, 10 end
            map.data[#map.data + 1], map.dataCalls = file, map.dataCalls + 1
        end,
        clearData = function()
            assert(map.idle >= 3, "data dropped while the render thread may still read it")
            map.data, map.dataCalls = {}, map.dataCalls + 1
        end,
        getCenterWorldX = function() return map.x end, getCenterWorldY = function() return map.y end,
        getZoomF = function() return map.zoom end,
        setZoom = function(_, z) map.zoom = z end,
        centerOn = function(_, x, y) map.x, map.y = x, y end,
    }
    ISWorldMap_instance = map -- 原版 ShowWorldMap 先存單例、再 initDataAndStyle、再套用（:1506-1515）
    map:initDataAndStyle()
    map:setHideUnvisitedAreas(map.hideUnvisitedAreas)
    return map
end
return {
    events = Events, messages = messages,
    setup = function(mp, allKnown) client = mp; engineKnown = allKnown; SandboxVars.Map.MapAllKnown = allKnown end,
    spoofKnown = function(value) SandboxVars.Map.MapAllKnown = value end,
    fail = function(value) failVisited = value end,
    clear = resetCells,
    loadKnown = function() visited:setKnownInCells(minCX, minCY, maxCX, maxCY) end,
    partial = function()
        resetCells()
        -- 每一帶都有 known（四角也全知），仍有內部未知：ANY-of/角落不能證明全圖已知。
        for y = 0, height() - 1, 32 do cells[y * width() + 1] = 2 end
        cells[width()] = 2; cells[(height() - 1) * width() + 1] = 2; cells[width() * height()] = 2
    end,
    raw = function(i) return cells[i] end,
    count = function() return width() * height() end,
    dirty = function() return dirty end,
    moveBounds = function() minCX = -3; minCY = 2; maxCX = -1; maxCY = 6; resetCells() end,
    mini = newMiniMap, world = newWorldMap,
    apply = applyToggleOptions,
    Core = Core,
    seat = function(pn) -- 座位 pn 的小地圖（建好並登記，同 ISMiniMap.InitPlayer）
        local map = newMiniMap()
        map.mapAPI = map
        miniMaps[pn] = { inner = map, javaObject = map.javaObject }
        return map
    end,
    -- 過 n 個遊戲格：先跑事件、再畫看得到的地圖
    frames = function(n)
        for _ = 1, n do
            frame = frame + 1
            Events.OnTickEvenPaused.fire()
            for map in pairs(open) do if map.draws then map.drawn = frame end end
        end
    end,
    show = function(map, v) open[map] = v or nil end,
    -- 離開到主選單再進存檔：Lua 重載，地圖元件全部重來，只有存檔自己的 ModData 留下
    enter = function(data) save = data; miniMaps = {}; ISWorldMap_instance = nil; open = {} end,
    fog = function(map, i)
        if not map.HideUnvisited or cells[i] % 2 == 1 then return "clear" end
        return cells[i] >= 2 and "thin" or "opaque"
    end,
}
]=]
local env = assert(compile(prefix .. section("reveal%-map") .. "\n" .. section("map%-toggles") .. "\n" .. section("worldmap%-init")
    .. "\n" .. section("map%-known") .. "\n" .. suffix, "fog-of-war"))()
local function allKnown()
    for i = 1, env.count() do
        assert(env.raw(i) == (i == 2 and 3 or 2), "incorrect known/visited flags at unit " .. i)
    end
end
local function tick() env.events.OnTickEvenPaused.fire() end
-- 切換開關：地圖正在畫，切完等到穩定
local function reveal(on) env.frames(2); env.Core.revealSet(on); env.frames(5) end

-- 原始回報：全圖已知仍有薄霧，地圖重建／設定重套不可把整層關掉。
for _, mp in ipairs({ false, true }) do
    for _, known in ipairs({ false, true }) do
        env.setup(mp, known); env.clear(); env.events.OnGameStart.fire()
        if not mp then
            -- SP 由引擎載入的 known 模擬在此，不要求 MOD 代做。
            assert(env.raw(1) == 0, "SP must stay with vanilla visited loading")
            if known then env.loadKnown() end
        end
        local mini, world = env.mini(), env.world()
        local expected = known and "thin" or "opaque"
        assert(env.fog(mini, 1) == expected and env.fog(world, 1) == expected, "map initialization disabled fog")
        env.apply(mini)
        assert(env.fog(mini, 1) == expected, "settings application disabled fog")
        assert(env.fog(mini, 2) == "clear" and env.fog(world, 2) == "clear", "visited area must remain clear")
        mini.HideUnvisited = false; env.apply(mini)
        assert(env.fog(mini, 1) == "clear", "must not override an intentional debug setting")
    end
end

-- 「顯示整張地圖（單人）」：打開＝所有座位的小地圖與世界地圖都不蓋霧，known／visited 一格都不變；關掉＝恢復原樣
local function cellsNow()
    local out = {}
    for i = 1, env.count() do out[i] = env.raw(i) end
    return table.concat(out)
end
for _, known in ipairs({ false, true }) do
    env.setup(false, known); env.clear(); env.enter({})
    if known then env.loadKnown() end
    local fogged = known and "thin" or "opaque"
    local p1, p2, world = env.seat(0), env.seat(1), env.world()
    local before, dirty = cellsNow(), env.dirty()
    local function all(state, label)
        for name, map in pairs({ p1 = p1, p2 = p2, world = world }) do
            assert(env.fog(map, 1) == state, label .. ": unvisited area on " .. name)
            assert(env.fog(map, 2) == "clear", label .. ": visited area on " .. name)
        end
    end
    assert(env.Core.revealOn() == false, "reveal must default to off")
    all(fogged, "default")
    reveal(true)
    assert(env.Core.revealOn() == true, "reveal value was not stored")
    all("clear", "reveal on")
    assert(p1.draws and p2.draws and world.draws, "a map was not drawn again after switching on")
    -- 開著時重建小地圖、重套設定、重建世界地圖，效果都還在
    p1, world = env.seat(0), env.world()
    env.apply(p2)
    all("clear", "reveal on after rebuild")
    env.Core.revealSet(false)
    assert(env.Core.revealOn() == false, "reveal value was not cleared")
    all(fogged, "reveal off again")
    -- 打開到一半又關掉：迷霧回來、地圖要看得到
    env.frames(2); env.Core.revealSet(true); env.frames(1); env.Core.revealSet(false); env.frames(5)
    all(fogged, "switched off halfway")
    assert(p2.draws and world.draws, "a map was not drawn again after switching off halfway")
    -- 每格都切一次：每次打開都重新數滿
    env.frames(2)
    for i = 1, 7 do env.Core.revealSet(i % 2 == 1); env.frames(1) end
    env.frames(5)
    all("clear", "switched every frame")
    env.Core.revealSet(false)
    -- 剛關掉世界地圖就打開開關、等的時候又開圖：舊畫面還在畫，一樣要等（setBoolean 替身會驗）
    env.frames(2); env.show(world, false); env.Core.revealSet(true); env.frames(1); env.show(world, true); env.frames(5)
    all("clear", "switched on right after closing the world map")
    env.Core.revealSet(false)
    p1, world = env.seat(0), env.world()
    all(fogged, "reveal off after rebuild")
    assert(cellsNow() == before and env.dirty() == dirty, "reveal must never write the exploration record")
end

-- 每個存檔分開：甲打開不影響乙，回到甲仍是打開
do
    env.setup(false, false); env.clear()
    local a, b = {}, {}
    env.enter(a); env.seat(0); reveal(true)
    env.enter(b)
    assert(env.fog(env.seat(0), 1) == "opaque" and env.fog(env.world(), 1) == "opaque", "reveal leaked into another save")
    env.enter(a)
    assert(env.fog(env.seat(0), 1) == "clear" and env.fog(env.world(), 1) == "clear", "reveal was not remembered by its save")

    -- 多人（自己開房的主機也是客戶端）：存檔裡的值是開也不生效，呼叫也不寫
    env.setup(true, false); env.enter({ MinidoracatMiniMap = { revealMap = true } })
    local mini, world = env.seat(0), env.world()
    assert(env.Core.revealOn() == false, "stored value must not count in multiplayer")
    assert(env.fog(mini, 1) == "opaque" and env.fog(world, 1) == "opaque", "stored value removed the fog in multiplayer")
    local data = {}
    env.enter(data); mini, world = env.seat(0), env.world()
    env.Core.revealSet(true)
    assert(env.fog(mini, 1) == "opaque" and env.fog(world, 1) == "opaque" and next(data) == nil,
        "reveal must do nothing in multiplayer")
    env.enter({})
end

-- 打開時世界地圖用不到的向量資料拿掉（底圖蓋滿、向量層全收起來才拿），其他情形都在；視角不能跳。
-- draw＝重畫一次：Features 關著的那幾張不讀資料（idle），連續三張以後才准拿掉
do
    env.setup(false, false); env.clear(); env.enter({})
    local world = env.world()
    local function draw(n)
        for _ = 1, n or 10 do
            world.idle = world.Features and 0 or (world.idle or 0) + 1
            env.Core.trimWorldMap(world)
        end
    end
    local function data() return table.concat(world.data, " ") end
    local function view() return world.x == 10500 and world.y == 7800 and world.zoom == 11.9 end
    draw()
    assert(data() == "forest roads addon" and world.dataCalls == 0, "switch off: map data must not be touched")
    reveal(true)
    draw()
    assert(data() == "" and world.Features == true and view(), "switch on: unused vector data was kept")
    env.Core.revealSet(false)
    draw()
    assert(data() == "forest roads addon" and world.Features == true and view(), "switch off again: data or view not restored")
    -- 拿到一半又關掉：引擎的畫法要還原，資料沒動過
    reveal(true); draw(2)
    assert(world.Features == false, "test setup: not in the middle of dropping")
    env.Core.revealSet(false); draw(1)
    assert(world.Features == true and data() == "forest roads addon", "switched off halfway: engine left in per-cell drawing")
    -- 等到一半別人把引擎的向量畫法開回去：重新等（clearData 替身會驗連續三張沒讀資料）
    reveal(true); draw(3); world.Features = true; draw()
    assert(data() == "" and world.Features == true, "waiting did not restart after someone turned the option back on")
    env.Core.revealSet(false); draw()
    -- 向量層要畫（關掉圖片化地圖、有地圖沒底圖、別的 MOD 疊在底圖上面的線）：資料要在，之後不反覆增刪
    reveal(true); draw()
    world.layers[#world.layers + 1] = { "Line", 13 }
    draw(1)
    assert(data() == "forest roads addon" and world.HideUnvisited == false and view(), "a visible vector layer lost its data")
    local calls = world.dataCalls
    draw(200)
    assert(world.dataCalls == calls and world.Features == true, "data was reloaded although nothing changed")
    world.layers[#world.layers] = nil; draw()
    assert(data() == "", "vector layer gone again: data was kept")
    world.layers[1][2] = 5; draw(61) -- 層數沒變、只改了顯示縮放
    assert(data() == "forest roads addon", "a re-enabled vector layer lost its data")
    world.layers[1][2] = 105; draw(70)
    -- 別人把引擎的向量畫法關掉：本來就不抄，不去動它
    env.setup(false, false); env.enter({ MinidoracatMiniMap = { revealMap = true } })
    world = env.world(); world.Features = false
    draw()
    assert(world.Features == false and world.dataCalls == 0, "per-cell drawing chosen by someone else was overridden")
    -- 除錯模式、多人（存檔裡的值是開）：不拿
    env.enter({ MinidoracatMiniMap = { revealMap = true } })
    world = env.world(); debugMode = true; draw(); debugMode = false
    assert(world.dataCalls == 0 and world.Features == true, "debug mode: map data must not be touched")
    env.setup(true, false); env.enter({ MinidoracatMiniMap = { revealMap = true } })
    world = env.world(); draw()
    assert(world.dataCalls == 0 and world.Features == true, "multiplayer: map data must not be touched")
    env.enter({})
end

env.setup(true, true); env.clear(); env.events.OnGameStart.fire(); allKnown()
local mini = env.mini()
-- 晚到封包且每帶都部分 known：最遲一輪三個 ticks 恢復全部，而不是只顧角落。
env.partial(); assert(env.fog(mini, 3) == "opaque")
for _ = 1, 3 do tick() end
allKnown(); assert(env.fog(mini, 3) == "thin")
local dirty = env.dirty()
for _ = 1, 120 do tick() end
assert(env.dirty() == dirty, "already-known sweeps must not dirty the fog texture")
-- 開局很久以後才到、且當前帶完全未知：快車道下一 tick 恢復遠端，無任意截止時間。
env.clear(); tick(); tick()
allKnown()

-- 停用不得補資料；重新啟用則立即補全，既有 visited 不受影響。
env.setup(true, false); env.clear(); tick()
assert(env.raw(1) == 0 and env.raw(2) == 3, "disabled MapAllKnown revealed or erased data")
env.spoofKnown(true); tick()
assert(env.raw(1) == 0, "Lua mirror overrode the authoritative sandbox option")
env.setup(true, true); tick(); allKnown()

-- 斷線／回主選單停止碰舊世界；換存檔重連必用新 bounds，不重複註冊。
for _, eventName in ipairs({ "OnDisconnect", "OnMainMenuEnter" }) do
    env.events[eventName].fire(); env.clear(); tick()
    assert(env.raw(1) == 0, "disconnected callback still changed map data")
    env.moveBounds(); env.events.OnGameStart.fire(); env.events.OnGameStart.fire(); allKnown()
end

-- 真實 API 錯誤可見，後續恢復仍重試，不把一次故障變永久停用。
env.clear(); env.fail(true); env.events.OnGameStart.fire(); tick()
assert(#env.messages == 1 and env.messages[1]:find("injected visited failure", 1, true), "missing error cause or log flood")
env.fail(false); tick(); allKnown()
print("test_fog_of_war: OK (fog states, single-player reveal, late snapshots, bounded repair, lifecycle, error recovery)")
