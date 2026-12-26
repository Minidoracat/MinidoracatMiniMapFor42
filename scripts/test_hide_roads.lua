-- registerMaps 的 hideVanillaRoads：真 runtime 模組聯測。那張地圖載入時，矩形裡的原版道路不畫、不導航、搜不到；
-- 沒載入、沒登記、寫錯時和沒有這個功能一樣；原始街道資料用完要原樣還回去。
-- 用法：lua scripts/test_hide_roads.lua [client 目錄/]
local root = arg[1] or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/"
local VANILLA, PACK_MAP, PACK_MOD = "Muldraugh, KY", "Pack Map", "PackMod"
local compile = loadstring or load

local function slurp(name)
    local f = assert(io.open(root .. name, "rb"))
    local s = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    return s
end
local navCore = assert(compile(assert(slurp("MinidoracatMiniMap_NavRoute.lua"):match(
    "%-%- test:navroute%-core:start\n(.-)\n%-%- test:navroute%-core:end")) .. "\nreturn NavCore", "nav-core"))()

local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if math.abs(a[i] - b[i]) > 1e-6 then return false end end
    return true
end
local function text(p) return "(" .. table.concat(p, ",") .. ")" end
local function copy(t) local out = {}; for i = 1, #t do out[i] = t[i] end; return out end

-- java.util.ArrayList：真的會改內容（藏路時暫換 raw 清單）
local function javaList(items)
    return {
        items = items,
        size = function(s) return #s.items end,
        get = function(s, i) return assert(s.items[i + 1], "index out of bounds") end,
        set = function(s, i, v) assert(s.items[i + 1], "index out of bounds"); s.items[i + 1] = v end,
        add = function(s, v) s.items[#s.items + 1] = v end,
        remove = function(s, v)
            for i = 1, #s.items do if s.items[i] == v then table.remove(s.items, i); return true end end
            return false
        end,
    }
end
local function rawStreet(owner, points, name, width)
    local st = { owner = owner, points = copy(points), name = name, width = width }
    function st:getOwner() return self.owner end
    function st:createCopy(to) return rawStreet(to, self.points, self.name, self.width) end
    function st:getNumPoints() return #self.points / 2 end
    function st:getPointX(i) return self.points[i * 2 + 1] end
    function st:getPointY(i) return self.points[i * 2 + 2] end
    function st:getWidth() return self.width end
    function st:setWidth(w) self.width = w end
    function st:getUntranslatedText() return self.name end
    function st:setUntranslatedText(n) self.name = n end
    function st:getTranslatedText() return self.name end
    function st:removePoint(i) table.remove(self.points, i * 2 + 2); table.remove(self.points, i * 2 + 1) end
    function st:setPoint(i, x, y) self.points[i * 2 + 1], self.points[i * 2 + 2] = x, y end
    function st:addPoint(x, y) self.points[#self.points + 1] = x; self.points[#self.points + 1] = y end
    function st:clipToObscuredCells()
        local p = self.points
        self.split = not (#p == 4 and p[1] == p[3] and p[2] == p[4]) and { name = self.name, points = copy(p) } or nil
    end
    st:clipToObscuredCells()
    return st
end
local function event()
    local fns = {}
    return { Add = function(fn) fns[#fns + 1] = fn end, fire = function() for _, fn in ipairs(fns) do fn() end end }
end

-- 羅斯伍德的真座標（原版 streets.xml）：Rosewood Road 中段、Catkin St 尾段被那張圖鋪成草地
local ROSEWOOD = { 8273, 11780, 8273, 11982, 8330, 11982, 8337, 11985, 8342, 11990, 8347, 12000, 8347, 12316 }
local CATKIN = { 8372, 11777, 8380.5, 11777, 8386, 11779.5, 8389, 11783, 8391, 11787, 8391, 12060,
    8386.5, 12070.5, 8379, 12077.5, 8370, 12082, 8351, 12082 }
local FIDDLER = { 8343, 12323.5, 10585, 12324.5 }
local MARTIN = { 8369, 11776, 8276, 11777 } -- 接北邊兩條的橫路
local HIDDEN_LANE = { 8350, 12020, 8380, 12020 } -- 虛構：整條都在矩形裡
local RECTS = { { 8340, 12000, 8400, 12125 } }
local function vanillaRows()
    return {
        { "Rosewood Road", 8, ROSEWOOD }, { "Catkin St", 6, CATKIN }, { "Fiddler's Trail", 15, FIDDLER },
        { "St Martin's Road", 8, MARTIN }, { "Hidden Lane", 6, HIDDEN_LANE },
    }
end

-- o：maps＝{ [目錄]=列 }（預設只有原版）、order＝Map= 順序、land＝有自己地塊的目錄、active＝啟用的 mod、
-- rects＝false 表示不登記、entry＝覆寫條目欄位、lang、wrap＝"in"／"out" 外部翻譯層、roads＝玩家自訂道路
local function world(o)
    o = o or {}
    local maps = o.maps or { [VANILLA] = vanillaRows() }
    local order = o.order or { PACK_MAP, VANILLA }
    local land = o.land or { [PACK_MAP] = true, [VANILLA] = true }
    local files, raws = {}, {}
    local function addFile(path, rows)
        local data = { file = path }
        local streets = {}
        for i, r in ipairs(rows) do streets[i] = rawStreet(data, r[3], r[1], r[2]) end
        data.list = javaList(streets)
        files[path] = data
        for i, st in ipairs(streets) do raws[#raws + 1] = { data = data, at = i, st = st, name = st.name, width = st.width, points = copy(st.points) } end
    end
    for dir, rows in pairs(maps) do addFile("media/maps/" .. dir .. "/streets.xml", rows) end
    for path, rows in pairs(o.extra or {}) do addFile(path, rows) end
    local w = { scratch = 0, lots = 0, logs = {}, files = files }
    local function makeMap(scratch)
        local loaded, list, shown = {}, {}, {}
        local api = {
            addStreetData = function(_, path)
                if o.failAdd and not scratch then error("loader exploded") end
                local data = files[path]
                if not data or loaded[path] then return end
                loaded[path], list[#list + 1] = data, data
                for _, st in ipairs(data.list.items) do
                    if st.split then shown[#shown + 1] = { name = st.split.name, points = st.split.points, file = path } end
                end
            end,
            getStreetDataCount = function() return #list end,
            getStreetDataByIndex = function(_, i) return list[i + 1] end,
            getStreetDataByRelativeFileName = function(_, path) return loaded[path] end,
            clearStreetData = function() end,
        }
        local mapAPI = { getStreetsAPI = function() return api end }
        return { javaObject = { getAPIv3 = function() return mapAPI end }, mapAPI = mapAPI, shown = shown }
    end
    local entry = { mapDir = PACK_MAP, mapMod = PACK_MOD, bounds = { 8192, 11776, 8448, 12288 },
        hideVanillaRoads = o.rects == nil and RECTS or o.rects or nil }
    for k, v in pairs(o.entry or {}) do entry[k] = v end
    local dirs
    local function setDirs(list)
        dirs = nil
        if list then dirs = {}; for i, d in ipairs(list) do dirs[d] = i end end
    end
    setDirs(o.order ~= false and order)
    w.setDirs = setDirs
    local core = {
        ready = true, getBoolOption = function(_, d) return d end, getLoadedMapDirs = function() return dirs end,
        registeredPacks = { { owner = "Pack", entries = { entry } } }, carrierStreets = o.carriers,
        roadsActive = o.roads and function() return o.roads end or nil,
    }
    local geometry, count = {}, 0
    for _, r in ipairs(vanillaRows()) do
        count = count + 1
        geometry[navCore.fingerprintKey({ pts = r[3], width = r[2] })] = "official:" .. count
    end
    local tick, initWorld = event(), event()
    local env = setmetatable({
        MinidoracatMiniMapCore = core, MinidoracatMiniMapAPI = {},
        MinidoracatMiniMapRoadPatches = {
            schemaVersion = 1, tag = "t", targetSrc = VANILLA, geometryCount = count, geometrySet = geometry,
            removeCount = 0, remove = {}, widthCount = 0, width = {}, surfaceCount = 0, surface = {},
            -- RoadPatch 補的無名線：在矩形裡的那段一樣要藏
            addCount = 1, add = { { id = "x", src = VANILLA, pts = { 8347, 12060, 8391, 12060 }, width = 6, surface = "paved", searchable = false } },
            bridgeCount = 0, bridge = {}, legacy = o.legacy, legacyCount = o.legacy and 1 or nil,
        },
        Events = { OnTick = event(), OnTickEvenPaused = tick, OnGameStart = event(), OnInitWorld = initWorld },
        Translator = { getLanguage = function() return { name = function() return o.lang or "EN" end } end },
        getTextOrNull = function(key) return o.texts and o.texts[key] end,
        getActivatedMods = function() return javaList(copy(o.active or { PACK_MOD })) end,
        getLotDirectories = function() return javaList(copy(dirs and order or {})) end,
        fileExists = function(path)
            if files[path] then return true end
            local dir, x, y = path:match("^media/maps/(.+)/(%-?%d+)_(%-?%d+)%.lotheader$")
            if not dir then return false end
            w.lots = w.lots + 1
            local owns = land[dir]
            -- 羅斯伍德只佔兩塊 256 格（32_46、32_47），沒有佔滿任何 300 格；"full"＝整片都是它的，"one"＝只有 32_46
            if (dir == PACK_MAP or owns == "part") and owns ~= "full" then
                return owns ~= nil and x == "32" and (y == "46" or y == "47" and owns ~= "one")
            end
            return owns ~= nil
        end,
        getStreets = function(data) return data.list end,
        getTimestampMs = function() return 1000 end,
        getSpecificPlayer = function(pn)
            if pn ~= 0 then return nil end
            return { getX = function() return w.px end, getY = function() return w.py end, getVehicle = function() return nil end }
        end,
        print = function(m) w.logs[#w.logs + 1] = tostring(m) end,
        UIWorldMap = { new = function() w.scratch = w.scratch + 1; return makeMap(true).javaObject end },
    }, { __index = _G })
    local function loader(ui, dir) ui.mapAPI:getStreetsAPI():addStreetData(dir .. "/streets.xml") end
    -- LangFor42 MapStreets_Flx 的做法：對 raw 清單裡每條街暫改名、載入、改回
    local function translating(inner)
        return function(ui, dir)
            local data, was = files[dir .. "/streets.xml"], {}
            for i, st in ipairs(data and data.list.items or {}) do
                was[i] = { st, st.name }
                st.name = "T:" .. st.name; st:clipToObscuredCells()
            end
            local ok, err = pcall(inner, ui, dir)
            for _, p in ipairs(was) do p[1].name = p[2]; p[1]:clipToObscuredCells() end
            if not ok then error(err, 0) end
        end
    end
    env.MapUtils = { initDirectoryStreetData = o.wrap == "in" and translating(loader) or loader }
    if o.inner then o.inner(env, w, makeMap) end
    for _, file in ipairs({ "MinidoracatMiniMap_NavRoute.lua", "MinidoracatMiniMap_StreetData.lua", "MinidoracatMiniMap_StreetRepairs.lua" }) do
        assert(loadfile(root .. file, "t", env))()
    end
    if o.wrap == "out" then env.MapUtils.initDirectoryStreetData = translating(env.MapUtils.initDirectoryStreetData) end
    w.core, w.env = core, env
    function w.load()
        w.ui = makeMap(false)
        for _, dir in ipairs(o.mapLoop or order) do
            local ok, err = pcall(env.MapUtils.initDirectoryStreetData, w.ui, "media/maps/" .. dir)
            assert(ok or o.failAdd, err)
        end
        return w
    end
    function w.newMap() return makeMap(false) end
    -- 原始街道：清單長度、順序、每條的名稱／路寬／點列都要和載入前一樣
    function w.untouched(label)
        local n = {}
        for _, r in ipairs(raws) do
            n[r.data] = (n[r.data] or 0) + 1
            assert(rawequal(r.data.list.items[r.at], r.st), label .. ": raw street list must be put back")
            assert(r.st.name == r.name and r.st.width == r.width and same(r.st.points, r.points), label .. ": raw street must stay as it was")
        end
        for data, count2 in pairs(n) do assert(#data.list.items == count2, label .. ": no extra raw streets may stay") end
    end
    function w.pieces(name, dir)
        local out = {}
        for _, s in ipairs(w.ui.shown) do
            if s.name == name and s.file == "media/maps/" .. (dir or VANILLA) .. "/streets.xml" then out[#out + 1] = s.points end
        end
        return out
    end
    function w.build()
        core.navKickEngine(w.ui)
        for _ = 1, 2000 do tick.fire() end
        local g, state, patchState = env.MinidoracatMiniMapAPI.getNavGraph()
        assert(state == "ready", "graph must build: " .. tostring(state) .. " " .. table.concat(w.logs, " | "))
        w.graph, w.patchState = g, patchState
        return w
    end
    function w.route(sx, sy, tx, ty)
        w.px, w.py = sx, sy
        return env.MinidoracatMiniMapAPI.requestRoute(0, tx, ty)
    end
    function w.nodesIn(r)
        local n = 0
        for i = 1, w.graph.nodeCount do
            local x, y = w.graph.nx[i], w.graph.ny[i]
            if x > r[1] and x < r[3] and y > r[2] and y < r[4] then n = n + 1 end
        end
        return n
    end
    function w.initWorld() initWorld.fire() end
    function w.logged(needle)
        for _, line in ipairs(w.logs) do if line:find(needle, 1, true) then return true end end
        return false
    end
    w.px, w.py = 8273, 11800
    return w
end

local ROSE_N = { 8273, 11780, 8273, 11982, 8330, 11982, 8337, 11985, 8342, 11990, 8347, 12000 }
local ROSE_S = { 8347, 12125, 8347, 12316 }
local CATKIN_N = { 8372, 11777, 8380.5, 11777, 8386, 11779.5, 8389, 11783, 8391, 11787, 8391, 12000 }
local function hiddenShown(w, label, prefix)
    prefix = prefix or ""
    local r, c = w.pieces(prefix .. "Rosewood Road"), w.pieces(prefix .. "Catkin St")
    assert(#r == 2 and same(r[1], ROSE_N) and same(r[2], ROSE_S),
        label .. ": the middle of Rosewood Road must go, both ends stay: " .. (r[1] and text(r[1]) or "none"))
    assert(#c == 1 and same(c[1], CATKIN_N), label .. ": the tail of Catkin St must go")
    assert(#w.pieces(prefix .. "Hidden Lane") == 0, label .. ": a road fully inside shows no label")
    assert(same(w.pieces(prefix .. "Fiddler's Trail")[1], FIDDLER) and same(w.pieces(prefix .. "St Martin's Road")[1], MARTIN),
        label .. ": roads outside the rectangle stay whole")
    w.untouched(label)
end
local function plainShown(w, label)
    assert(#w.pieces("Rosewood Road") == 1 and same(w.pieces("Rosewood Road")[1], ROSEWOOD)
        and same(w.pieces("Catkin St")[1], CATKIN) and #w.pieces("Hidden Lane") == 1, label .. ": vanilla roads must stay whole")
    w.untouched(label)
end
local function indexed(w, name)
    for _, e in ipairs(w.core.navStreetIndex() or {}) do if e.name == name then return e end end
end

-- 1. 主要情境：顯示、導航、搜尋
do
    local w = world().load().build()
    hiddenShown(w, "loaded map")
    assert(w.patchState == "applied", "hiding happens after the road patch was certified")
    assert(w.nodesIn(RECTS[1]) == 0, "no road node may remain inside the rectangle, patch lines included")
    assert(indexed(w, "Rosewood Road") and not indexed(w, "Hidden Lane"), "a road that is completely hidden is not searchable")
    -- 給 _Search.lua 的烘焙英文表看：只有整條都藏掉的才算
    local gone = w.core.navStreetIndex().gone
    assert(gone["hidden lane"] and gone[8350 * 100000 + 12020] and not gone["rosewood road"] and not gone[8273 * 100000 + 11780],
        "only completely hidden roads are reported as gone")
    local r = assert(w.route(8347, 11995, 8347, 12130))
    assert(r.ey == 12000 and r.len < 10, "the gap must not be bridged: the route stops at the cut, 130 squares short")
    assert(w.route(8273, 11800, 8391, 11990), "the kept northern parts still route")
    local south = assert(w.route(8347, 12300, 8347, 12130), "the kept southern part still routes")
    assert(math.abs(south.ey - 12130) < 0.01, "the southern stub reaches its cut end")
    local plain = world({ rects = false }).load().build()
    plainShown(plain, "nothing registered")
    assert(plain.scratch == 0, "nobody uses it: no scratch map, no street reads")
    assert(plain.lots == 0 or not plain.logged("hide"), "nobody uses it: nothing to report")
    local through = assert(plain.route(8347, 11995, 8347, 12130))
    assert(math.abs(through.len - 135) < 1, "without the feature the old road still goes straight through")
end

-- 2. 不生效：沒啟用、沒載入、那裡沒有它的地（只缺一塊也算）、排在原版後面（地面是原版的）；目錄還讀不到時先照舊，讀到了再判
for label, o in pairs({
    ["mod not active"] = { active = { "Other" } }, ["map not in Map="] = { order = { VANILLA } },
    ["map owns no land there"] = { land = { [VANILLA] = true } }, ["map below vanilla"] = { order = { VANILLA, PACK_MAP } },
    ["map owns one of two lots"] = { land = { [PACK_MAP] = "one", [VANILLA] = true } },
}) do
    local w = world(o).load().build()
    plainShown(w, label)
    assert(w.nodesIn(RECTS[1]) > 0 and indexed(w, "Hidden Lane"), label .. ": navigation must stay vanilla")
    assert(w.logged("lot that map does not have") == (o.land ~= nil), label .. ": only missing land is reported")
end
do -- mapMod 省略＝不查啟用；目錄只差大小寫算同一個，重複時看排前面的那個；世界裡沒有原版也不能出錯
    local w = world({ active = { "Other" } })
    w.core.registeredPacks[1].entries[1].mapMod = nil
    hiddenShown(w.load(), "mapMod omitted")
    w = world({ mapLoop = { PACK_MAP, VANILLA } })
    w.setDirs({ "pack map", "MULDRAUGH, KY" })
    hiddenShown(w.load(), "directories in another case")
    w.setDirs({ "muldraugh, ky", PACK_MAP, VANILLA })
    w.initWorld()
    plainShown(w.load(), "vanilla listed twice, once on top")
    w.setDirs({ PACK_MAP })
    w.initWorld()
    assert(#w.core.hiddenRoads() == 1, "a world without vanilla must not raise")
end
do -- 判定途中目錄變成讀不到：用同一次讀到的那份判完
    local w, reads = world(), 0
    w.core.getLoadedMapDirs = function() reads = reads + 1; return reads == 1 and { [PACK_MAP] = 1, [VANILLA] = 2 } or nil end
    hiddenShown(w.load(), "directories read once")
end
do
    local w = world({ mapLoop = { PACK_MAP, VANILLA } })
    w.setDirs(nil)
    plainShown(w.load(), "directories not ready")
    w.setDirs({ PACK_MAP, VANILLA })
    hiddenShown(w.load(), "directories ready later")
    w.setDirs({ VANILLA })
    w.initWorld()
    plainShown(w.load(), "next world without the map")
    w.setDirs({ PACK_MAP, VANILLA })
    w.initWorld()
    hiddenShown(w.load(), "next world with the map again")
end

-- 3. 寫錯：只丟掉這個欄位
local huge = {}
for i = 1, 65 do huge[i] = RECTS[1] end
for label, bad in pairs({
    ["not a table"] = "x", empty = {}, ["too many"] = huge, ["three numbers"] = { { 8340, 12000, 8400 } },
    text = { { 8340, 12000, 8400, "12125" } }, ["not a number"] = { { 8340, 12000, 0 / 0, 12125 } },
    reversed = { { 8400, 12000, 8340, 12125 } }, ["outside bounds"] = { { 8340, 12000, 8449, 12125 } },
    ["one bad of two"] = { RECTS[1], { 8340, 12000, 8340.5, 12125 } }, ["flat list"] = { 8340, 12000, 8400, 12125 },
}) do
    local w = world({ rects = bad }).load()
    plainShown(w, label)
    assert(w.logged("invalid hideVanillaRoads from Pack for Pack Map"), label .. ": must be reported")
end
-- 沒寫 bounds 時：無限大、大到加 1 不會變的座標（地塊迴圈會跑不完）、路網座標範圍外
for label, r in pairs({ infinite = { 0, 0, 1 / 0, 1 / 0 }, enormous = { 2 ^ 61, 0, 2 ^ 61 + 1024, 1 },
    ["side too long"] = { 8340, 12000, 8400, 14049 }, ["right of the world"] = { 262143, 0, 262144, 1 }, ["left of the world"] = { -32769, 0, -32768, 1 } }) do
    local w = world({ entry = { hideVanillaRoads = { r }, bounds = false } }).load()
    plainShown(w, label)
    assert(w.logged("invalid hideVanillaRoads"), label .. ": must be reported")
end
for _, dir in ipairs({ false, "" }) do
    local w = world({ entry = { mapDir = dir } }).load()
    plainShown(w, "no mapDir")
    assert(w.logged("invalid hideVanillaRoads"), "mapDir is required")
end

-- 4. 和翻譯層疊在一起（LangFor42 包在外面或裡面）、載入中途出錯、同一份資料巢狀載入
hiddenShown(world({ wrap = "in" }).load(), "translation inside", "T:")
hiddenShown(world({ wrap = "out" }).load(), "translation outside", "T:")
do
    local w = world({ failAdd = true })
    w.load()
    w.untouched("loader error")
end
do
    local innerShown
    local w
    w = world({ inner = function(env, self, makeMap)
        local base, busy = env.MapUtils.initDirectoryStreetData, false
        env.MapUtils.initDirectoryStreetData = function(ui, dir)
            if dir == "media/maps/" .. VANILLA and not busy then
                busy = true
                local other = makeMap(false)
                env.MapUtils.initDirectoryStreetData(other, dir) -- 外層窗口還開著，另一張地圖也載同一份
                innerShown = other.shown
            end
            base(ui, dir)
        end
    end })
    w.load()
    hiddenShown(w, "outer window")
    local count = 0
    for _, s in ipairs(innerShown) do if s.name == "Rosewood Road" then count = count + 1 end end
    assert(count == 2, "a nested load of the same file cuts exactly once, got " .. count)
end
do -- 切到第二條街時出錯，接著原本的 loader 又巢狀載入同一份：副本不得被換回原始清單
    local w = world({ inner = function(env, _, makeMap)
        local base, busy = env.MapUtils.initDirectoryStreetData, false
        env.MapUtils.initDirectoryStreetData = function(ui, dir)
            if dir == "media/maps/" .. VANILLA and not busy then
                busy = true
                env.MapUtils.initDirectoryStreetData(makeMap(false), dir)
            end
            base(ui, dir)
        end
    end })
    local catkin, broke = w.files["media/maps/" .. VANILLA .. "/streets.xml"].list.items[2], false
    local real = catkin.createCopy
    catkin.createCopy = function(...)
        if not broke then broke = true; error("copy failed") end
        return real(...)
    end
    w.load()
    assert(broke and w.logged("street data unavailable"), "fixture: the outer window must fail half way")
    w.untouched("nested load after a failed window")
end

-- 5. 別張圖帶的原版複本：照抄的一樣藏（否則會把路接回來），排上排下都一樣；作者改過的路不動。
-- 上面有別張圖的地塊也照藏：引擎逐格合併，共用 256 格地塊不代表蓋住（落明湖、特拉帕湖鎮和羅斯伍德那張各佔一邊）
local OTHER, CHANGED = "Copy Map", { 8347, 11990, 8350, 12060, 8347, 12130 }
local function withCopy(order, land)
    return world({ order = order, land = land, maps = { [VANILLA] = vanillaRows(),
        [OTHER] = { { "Rosewood Road", 8, ROSEWOOD }, { "Author Road", 8, CHANGED } } } }).load()
end
do
    local w = withCopy({ PACK_MAP, OTHER, VANILLA }, { [PACK_MAP] = true, [OTHER] = true, [VANILLA] = true })
    assert(#w.pieces("Rosewood Road", OTHER) == 2, "a copied vanilla road under the map is hidden too")
    assert(#w.pieces("Author Road", OTHER) == 1 and same(w.pieces("Author Road", OTHER)[1], CHANGED), "an author's own road is kept")
    w.untouched("copy below")
    w.build()
    local r = assert(w.route(8347, 11995, 8347, 12130))
    assert(math.abs(r.ey - 12130) < 0.01 and w.nodesIn(RECTS[1]) == 1, "the author's own road is still the way through")
    local above = withCopy({ OTHER, PACK_MAP, VANILLA }, { [PACK_MAP] = true, [OTHER] = true, [VANILLA] = true })
    assert(#above.pieces("Rosewood Road", OTHER) == 2 and #above.pieces("Author Road", OTHER) == 1, "a copy above it is hidden too")
    hiddenShown(above, "another map sharing the lot on top")
    local landless = withCopy({ OTHER, PACK_MAP, VANILLA }, { [PACK_MAP] = true, [VANILLA] = true })
    assert(#landless.pieces("Rosewood Road", OTHER) == 2, "a copy above it without land there is hidden")
end
do -- 導航也不能沿複本走。別張圖抄的是上一版原版幾何（點列和現行不同，抽取時不會併成同一條）
    local old = { 8273, 11780, 8273, 11982, 8347, 12000, 8347, 12316 }
    local function through(order)
        local w = world({ order = order, land = { [PACK_MAP] = true, [OTHER] = true, [VANILLA] = true },
            maps = { [VANILLA] = vanillaRows(), [OTHER] = { { "Rosewood Road", 8, old } } },
            legacy = { [navCore.fingerprintKey({ pts = old, width = 8 })] = { width = 8, pts = ROSEWOOD } } }).load().build()
        return assert(w.route(8347, 12005, 8347, 12130)).ey == 12130
    end
    assert(not through({ PACK_MAP, OTHER, VANILLA }), "an old copy must not reconnect the hidden stretch")
    assert(not through({ OTHER, PACK_MAP, VANILLA }), "an old copy above it must not reconnect it either")
    assert(through({ OTHER, VANILLA, PACK_MAP }), "fixture: the old copy goes straight through when nothing is hidden")
end
do -- 上面那張圖只有兩塊 256 格地、湊不滿 300 格：複本在抽取時會被併掉，畫面與導航仍要同一個答案
    local w = world({ order = { OTHER, PACK_MAP, VANILLA }, land = { [PACK_MAP] = true, [OTHER] = "part", [VANILLA] = true },
        maps = { [VANILLA] = vanillaRows(), [OTHER] = { { "Hidden Lane", 6, HIDDEN_LANE } } } }).load().build()
    assert(#w.pieces("Hidden Lane", OTHER) == 0 and w.nodesIn(RECTS[1]) == 0 and not indexed(w, "Hidden Lane"),
        "map and navigation must agree on whose ground it is")
end
do -- 補充道路照抄原版點列時同一套規則
    local file = "media/pack/extra.xml"
    local w = world({ land = { [PACK_MAP] = "full", [VANILLA] = true }, extra = { [file] = { { "Rosewood Road", 8, ROSEWOOD }, { "Author Road", 8, CHANGED } } },
        entry = { streetSupplement = { schemaVersion = 1, mapMod = PACK_MOD, mapDir = PACK_MAP, file = file, upstreamStreetCount = 0, roadCount = 2, names = {} } } }).load()
    local cut, own = 0, 0
    for _, s in ipairs(w.ui.shown) do
        if s.file == file then if s.name == "Rosewood Road" then cut = cut + 1 else own = own + 1 end end
    end
    assert(cut == 2 and own == 1, "a supplement's copied vanilla road is cut, its own road stays: " .. cut .. "/" .. own)
    w.untouched("supplement")
end

-- 6. 翻譯載體（目錄清單沒有它、直接載檔）與退回的官方英文檔：同樣切；舊版幾何先升級再切
do
    local old = { 8273, 11780, 8273, 11982, 8347, 12000, 8347, 12316 }
    local rows = vanillaRows()
    rows[1] = { "CN Rosewood", 8, old }
    rows[6] = { "Test Railroad", 6, { 8330, 12050, 8410, 12050 } } -- 鐵路不在 RoadPatch 指紋表裡
    rows[7] = { "CN Changed", 6, { 8330, 12060, 8410, 12060 } } -- 和原版對不起來的線：畫面照畫、導航照走，兩邊要一樣
    local function carrierWorld(order)
        return world({ active = { PACK_MOD, "B42Trans_CN" }, order = order, mapLoop = {},
            maps = { [VANILLA] = vanillaRows(), ["Riverside, KY"] = rows },
            carriers = { { mod = "B42Trans_CN", file = "media/maps/Riverside, KY/streets.xml", langs = { CN = true } } },
            legacy = { [navCore.fingerprintKey({ pts = old, width = 8 })] = { width = 8, pts = ROSEWOOD } } }).load()
    end
    local below = carrierWorld({ VANILLA, PACK_MAP })
    below.core.addCarrierStreetData(below.ui, "media/maps/Riverside, KY/streets.xml")
    assert(#below.pieces("CN Rosewood", "Riverside, KY") == 1 and #below.pieces("Hidden Lane", "Riverside, KY") == 1,
        "vanilla ground on top: a carrier without land of its own must not hide anything either")
    local w = carrierWorld({ PACK_MAP, VANILLA })
    w.core.addCarrierStreetData(w.ui, "media/maps/Riverside, KY/streets.xml")
    assert(#w.pieces("Test Railroad", "Riverside, KY") == 2, "railroads of a known carrier are vanilla streets")
    assert(#w.pieces("CN Changed", "Riverside, KY") == 1 and w.build().nodesIn(RECTS[1]) == 0 and w.route(8330, 12060, 8410, 12060).len == 80,
        "map and navigation agree on a carrier line that matches no vanilla road")
    local cn = w.pieces("CN Rosewood", "Riverside, KY")
    assert(#cn == 2 and same(cn[1], ROSE_N) and same(cn[2], ROSE_S), "carrier streets are upgraded, then cut")
    w.untouched("carrier")
    w.ui = w.newMap()
    w.core.addCarrierStreetData(w.ui, "media/maps/" .. VANILLA .. "/streets.xml")
    hiddenShown(w, "official fallback file")
end

-- 7. 建圖細節（純 NavCore）
local function graph(streets, rects, patch, custom)
    local hide = navCore.hiddenRows(streets, rects, patch or {})
    local rows = copy(streets)
    for _, row in ipairs(custom or {}) do rows[#rows + 1] = row end
    local b = navCore.newBuild(rows, nil, hide)
    while not navCore.step(b, 100000) do end
    return b.graph
end
local function linked(g, ax, ay, bx, by)
    local function node(x, y)
        for i = 1, g.nodeCount do if math.abs(g.nx[i] - x) < 0.6 and math.abs(g.ny[i] - y) < 0.6 then return i end end
        error("no node at " .. x .. "," .. y)
    end
    return g.comp[node(ax, ay)] == g.comp[node(bx, by)]
end
do
    local west = { src = VANILLA, name = "A", width = 8, pts = { -30, 0, 0, 0 } }
    local east = { src = VANILLA, name = "B", width = 8, pts = { 0, 0, 30, 0 } }
    assert(linked(graph({ west, east }), -30, 0, 30, 0), "fixture: two roads meet at 0,0")
    assert(not linked(graph({ west, east }, { { -3, -1, 3, 1 } }), -30, 0, 30, 0),
        "a gap shorter than the snapping distance must stay a gap")
    -- 作者自己在矩形裡鋪的路照樣接得上兩頭
    local own = { src = "M", name = "Own", width = 8, pts = { -2, 0, 2, 0 } }
    assert(linked(graph({ west, east, own }, { { -3, -1, 3, 1 } }), -30, 0, 30, 0), "the author's own road reconnects both ends")
    -- 兩條原版路切在同一條線上、切口只隔 10 格（分隔道路就是這樣）：切口不互接，不會多出橫跨分隔帶的捷徑
    local lanes = { { src = VANILLA, name = "N", width = 8, pts = { 200, -130, -60, 0 } }, { src = VANILLA, name = "S", width = 8, pts = { 200, 130, -60, 0 } } }
    local box = { { -61, -20, -50, 30 } }
    assert(linked(graph(lanes), 200, -130, 200, 130), "fixture: the two lanes meet at -60,0")
    assert(not linked(graph(lanes, box), 200, -130, 200, 130), "two cut lanes must not join across the median")
    local copies, set = {}, {} -- 別張圖照抄的兩線也一樣
    for i = 1, 2 do
        copies[i] = { src = "M", name = "C", width = 8, pts = lanes[i].pts }
        set[navCore.fingerprintKey(copies[i])] = "official"
    end
    assert(not linked(graph(copies, box, { geometrySet = set }), 200, -130, 200, 130), "copied lanes must not join either")
    -- 旁邊一條原版路的路尾離兩個切口都很近：只接一邊，不能把缺口補回來
    local bent = { src = VANILLA, name = "Bent", width = 8, pts = { 50, 100, 100, 100, 105, 105, 110, 100, 150, 108 } }
    local side = { src = VANILLA, name = "Side", width = 8, pts = { 105, 50, 105, 98 } }
    local g = graph({ bent, side }, { { 100, 100, 110, 110 } })
    assert(not linked(g, 50, 100, 150, 108), "a side street near both cuts must not bridge them")
    assert(linked(g, 105, 50, 50, 100) or linked(g, 105, 50, 150, 108), "the side street still joins the nearer cut")
    -- 作者自己的路：路尾落在切口旁邊（矩形任何一邊，含貼著上邊、左邊的）就接上；從旁邊經過的要保留段真的碰到它
    local cross = { { src = VANILLA, name = "NS", width = 8, pts = { 0, -90, 0, 90 } }, { src = VANILLA, name = "WE", width = 8, pts = { -90, 0, 90, 0 } } }
    for _, end1 in ipairs({ { 3, -40, 0, -90 }, { 3, 40, 0, 90 }, { -40, 3, -90, 0 }, { 40, 3, 90, 0 } }) do
        local own2 = { src = "M", name = "Own", width = 8, pts = { end1[1], end1[2], 1, 1 } }
        assert(linked(graph({ cross[1], cross[2], own2 }, { { -40, -40, 40, 40 } }), end1[3], end1[4], own2.pts[3], own2.pts[4]),
            "an author's road ending beside a cut joins it: " .. text(own2.pts))
    end
    local mine = { src = "M", name = "Own", width = 8, pts = { -53, -40, -53, 40 } }
    assert(linked(graph({ lanes[1], mine }, { { -61, -20, -53, 30 } }), 200, -130, -53, 40), "a kept road that reaches the author's road joins it")
    -- 玩家的自訂道路從缺口中間穿過：不能讓別的玩家沿原版路走過缺口
    local mineOnly = { custom = true, usableBy = 1, ends = { "free", "free" }, name = "Mine", width = 6, pts = { 104, 70, 104, 130 }, segWidth = { 6 }, segSurface = { "paved" } }
    g = graph({ { src = VANILLA, name = "WE", width = 8, pts = { 50, 100, 150, 100 } } }, { { 100, 90, 108, 110 } }, nil, { mineOnly })
    assert(not linked(g, 50, 100, 150, 100), "a custom road crossing the gap must not reconnect the vanilla road")
    -- 整條都藏掉的路不留切口：同一點起頭的作者道路照常接旁邊的路
    g = graph({ { src = VANILLA, name = "Gone", width = 8, pts = { 150, 95, 150, 100, 155, 100 } }, { src = VANILLA, name = "Side", width = 8, pts = { 148, 50, 148, 150 } },
        { src = "M", name = "Own", width = 8, pts = { 150, 100, 200, 100 } } }, { { 149, 90, 156, 110 } })
    assert(linked(g, 148, 50, 200, 100), "a completely hidden road leaves no cut behind")
    -- 同一條路上 RoadPatch 拿掉的那段不是切口：照常吸附旁邊的路
    g = graph({ { src = VANILLA, name = "Patched", width = 8, pts = { -50, 0, 10, 0, 20, 0, 150, 0 }, segRemoved = { false, true, false } },
        { src = VANILLA, name = "Side", width = 8, pts = { 14, -50, 14, 50 } } }, { { 100, -5, 110, 5 } })
    assert(linked(g, -50, 0, 14, -50) and not linked(g, 14, -50, 150, 0), "only the hidden stretch makes cuts")
    -- 同一條路的另一個版本有封路時，兩種缺口都要在
    local rows = { { src = VANILLA, kin = 1, name = "R", width = 8, pts = { 0, 0, 600, 0 } },
        { src = "M", kin = 1, name = "R", width = 8, pts = { 0, 0, 400, 0, 420, 0, 600, 0 }, segRemoved = { false, true, false } } }
    local b = navCore.newBuild(rows, function(cx) return cx < 1 and VANILLA or "M" end, navCore.hiddenRows(rows, { { 100, -5, 120, 5 } }, {}))
    while not navCore.step(b, 100000) do end
    assert(not linked(b.graph, 0, 0, 300, 0) and not linked(b.graph, 300, 0, 600, 0), "a closed stretch and a hidden stretch both stay gaps")
    -- 不知道來源的路（別的 MOD 用自訂檔名載入）不是原版
    assert(navCore.hiddenRows({ { width = 8, pts = { 0, 0, 50, 0 } } }, { { 10, -5, 20, 5 } }, {}).count == 0, "a street of unknown origin is not vanilla")
    -- 矩形裡沒有路線、只有兩側路尾互相吸附的接線會穿過去：一樣不接
    local near2 = { { src = VANILLA, name = "L", width = 8, pts = { -50, 0, -3, 0 } }, { src = VANILLA, name = "R", width = 8, pts = { 3, 0, 50, 0 } } }
    assert(linked(graph(near2), -50, 0, 50, 0), "fixture: two road ends 6 squares apart join")
    assert(not linked(graph(near2, { { -2, -20, 2, 20 } }), -50, 0, 50, 0), "joining must not run through a hidden area")
    -- 投影點貼著矩形邊、實際合流點在 1 格外的路尾：看實際那條接線
    local corner = { { src = VANILLA, name = "A", width = 8, pts = { 100, 50, 100, 89 } }, { src = VANILLA, name = "B", width = 8, pts = { 37, 100, 101, 100 } } }
    assert(linked(graph(corner), 100, 50, 37, 100), "fixture: the road end joins the other road's end")
    assert(not linked(graph(corner, { { 100, 90, 101, 100 } }), 100, 50, 37, 100), "the real joining line is the one that counts")
    -- 原版那條在這格根本沒畫（地是作者的）：不能在那裡留切口、把作者自己的路口拆掉
    local function gated(rowsIn, rects, owner)
        local bb = navCore.newBuild(rowsIn, function() return owner end, navCore.hiddenRows(rowsIn, rects, {}))
        while not navCore.step(bb, 100000) do end
        return bb.graph
    end
    g = gated({ { src = VANILLA, name = "Under", width = 8, pts = { 50, 100, 150, 100 } }, { src = "M", name = "Own", width = 8, pts = { 100, 100, 150, 100 } },
        { src = "M", name = "Side", width = 8, pts = { 96, 50, 96, 150 } } }, { { 100, 90, 110, 110 } }, "M")
    assert(linked(g, 150, 100, 96, 50), "a vanilla road that is not drawn there leaves no cut")
    -- 切口剛好落在 300 格分格旁邊：仍是切口，玩家自訂道路的路尾接得上
    g = gated({ { src = VANILLA, name = "WE", width = 8, pts = { 200, 100, 400, 100 } }, { custom = true, usableBy = 1, ends = { "snap", "snap" }, name = "Mine",
        width = 6, pts = { 305, 100, 315, 100 }, segWidth = { 6 }, segSurface = { "paved" } } }, { { 300.125, 90, 330, 110 } }, nil)
    assert(linked(g, 200, 100, 315, 100), "a cut beside a 300-square boundary is still a cut")
    -- 沒有人登記：每個節點、每條邊都和不傳參數時一樣
    local plain = navCore.newBuild({ west, east, own }, nil)
    while not navCore.step(plain, 100000) do end
    local a, c = graph({ west, east, own }, { { 900, 900, 910, 910 } }), plain.graph
    assert(a.nodeCount == c.nodeCount and a.segCount == c.segCount and a.nodeCount > 0, "rectangles that touch no road change nothing")
end
do -- 半開區間、反向、斜線、相鄰矩形、多次進出
    local function kept(pts, rects)
        local parts = navCore.rectParts(pts, rects)
        return parts and navCore.keptPieces(pts, parts) or { pts }
    end
    local box = { { 10, 10, 20, 20 } }
    assert(#kept({ 20, 0, 20, 30 }, box) == 1 and #kept({ 0, 20, 30, 20 }, box) == 1, "right and bottom edges are outside")
    assert(#kept({ 10, 0, 10, 30 }, box) == 2 and #kept({ 0, 10, 30, 10 }, box) == 2, "left and top edges are inside")
    assert(#kept({ 0, 10, 10, 0 }, box) == 1 and #kept({ 0, 20, 10, 10 }, box) == 1, "touching a corner cuts nothing")
    local forward, back = kept({ 0, 15, 30, 15 }, box), kept({ 30, 15, 0, 15 }, box)
    assert(same(forward[1], { 0, 15, 10, 15 }) and same(forward[2], { 20, 15, 30, 15 }), "straight cut")
    assert(same(back[1], { 30, 15, 20, 15 }) and same(back[2], { 10, 15, 0, 15 }), "same cut in the other direction")
    assert(same(kept({ 0, 0, 30, 30 }, box)[1], { 0, 0, 10, 10 }), "diagonal cut")
    assert(#kept({ 0, 15, 40, 15 }, { { 10, 10, 20, 20 }, { 20, 10, 30, 20 } }) == 2, "touching rectangles leave no sliver")
    assert(#kept({ 0, 15, 40, 15 }, { { 22, 10, 30, 20 }, { 10, 10, 20, 20 } }) == 3, "in and out twice")
    assert(#kept({ 12, 12, 18, 18 }, box) == 0, "fully inside")
    assert(same(kept({ 0, 15, 10, 15, 25, 15 }, box)[2], { 20, 15, 25, 15 }), "a vertex on the edge")
end

-- 8. 玩家自訂道路穿過矩形：不受影響
do
    local w = world({ roads = { { usableBy = 1, road = { name = "Mine", pts = { 8347, 11995, 8347, 12130 },
        segWidth = { 6 }, segSurface = { "paved" }, ends = { "snap", "snap" } } } } }).load().build()
    local r = assert(w.route(8342, 11990, 8347, 12135))
    assert(r.len < 160 and r.ey == 12135, "a road the player drew through the hidden area still works: " .. r.len)
end
print("test_hide_roads: PASS (display, navigation, search, activation, bad input, translation layers, nested load, map copies, carriers, short gaps, custom roads)")
