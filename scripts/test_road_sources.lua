-- Full production extraction -> patch -> graph: source names are not geometry identities.
local navPath = arg[1] or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_NavRoute.lua"
local file = assert(io.open(navPath, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()
local compile = loadstring or load
local body = assert(source:match("%-%- test:navroute%-core:start\n(.-)\n%-%- test:navroute%-core:end"))
local nav = assert(compile(body .. "\nreturn NavCore", "road-source-core"))()
local canonical = "Muldraugh, KY"
local official = {
    { name = "West Road", width = 8, pts = { 0, 150, 20, 150 } },
    { name = "East Road", width = 8, pts = { 40, 150, 60, 150 } },
    { name = "Long Way", width = 8, pts = { 0, 150, 0, 500, 60, 500, 60, 150 } },
}
local patch = {
    schemaVersion = 1, tag = "source-regression", targetSrc = canonical,
    geometryCount = #official, geometrySet = {},
    removeCount = 0, remove = {}, widthCount = 0, width = {}, surfaceCount = 0, surface = {},
    addCount = 1, add = {
        { id = "missing-link", src = canonical, pts = { 20, 150, 40, 150 }, width = 8, surface = "paved", searchable = false },
    },
    bridgeCount = 0, bridge = {},
}
for i, st in ipairs(official) do patch.geometrySet[nav.fingerprintKey(st)] = "official:" .. i end
local function copyRows(rows, prefix)
    local copy = {}
    for i, st in ipairs(rows) do
        local pts = {}
        for pi, value in ipairs(st.pts) do pts[pi] = value end
        copy[i] = { name = (prefix or "") .. st.name, width = st.width, pts = pts }
    end
    return copy
end
local function list(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end
local function event()
    local handlers = {}
    return { Add = function(fn) handlers[#handlers + 1] = fn end,
        fire = function() for _, fn in ipairs(handlers) do fn() end end }
end
local function world(sources, dirs, physical, opts)
    opts = opts or {}
    local containers, byRel, loadedDirs, prints, supplements = {}, {}, {}, {}, {}
    local reads = 0
    for i, entry in ipairs(sources) do
        local records = {}
        for si, row in ipairs(entry.rows) do
            records[si] = {
                getNumPoints = function() reads = reads + 1; return #row.pts / 2 end,
                getUntranslatedText = function() return row.name end,
                -- 42.21 Translator.getText(raw)；模擬 debug translationPrefix（缺鍵加 "!"）
                getTranslatedText = function() return "!" .. row.name end,
                getWidth = function() return row.width end,
                getPointX = function(_, pi) return row.pts[pi * 2 + 1] end,
                getPointY = function(_, pi) return row.pts[pi * 2 + 2] end,
            }
        end
        local container = { streets = list(records) }
        containers[i] = container
        if entry.supplement then -- addon 補充道路檔：路徑不在地圖目錄裡，歸屬仍是那張地圖
            supplements[entry.dir] = { file = "media/minimap/streets/" .. entry.dir .. ".xml" }
            byRel[supplements[entry.dir].file:lower()] = container
        else
            byRel[("media/maps/" .. entry.dir .. "/streets.xml"):lower()] = container
        end
    end
    for i, dir in ipairs(dirs) do loadedDirs[dir] = i end
    local streetAPI = {
        getStreetDataCount = function() return #containers end,
        getStreetDataByIndex = function(_, i) return containers[i + 1] end,
        getStreetDataByRelativeFileName = function(_, rel) return byRel[rel:lower()] end,
    }
    local tick = event()
    local player = { getX = function() return opts.px or 5 end, getY = function() return opts.py or 150 end,
        getVehicle = function() return {} end }
    local env = setmetatable({
        print = function(line) prints[#prints + 1] = line end,
        Events = { OnTick = event(), OnTickEvenPaused = tick, OnGameStart = event() },
        MinidoracatMiniMapAPI = {}, MinidoracatMiniMapRoadPatches = opts.patch or patch,
        MinidoracatMiniMapCore = { ready = true, getBoolOption = function(_, fallback) return fallback end,
            getLoadedMapDirs = function() return loadedDirs end,
            streetSupplement = function(dir) return supplements[dir] end,
            roadsActive = opts.roads and function() return opts.roads end or nil,
            streetDisplayName = opts.displayName,
            streetRepair = function(_, src, index) return src and opts.repairs and opts.repairs[src] and opts.repairs[src][index] end },
        getLotDirectories = function() return list(dirs) end,
        getStreets = function(data) return data.streets end,
        getSpecificPlayer = function() return player end,
        getTimestampMs = function() return 1000 end,
        fileExists = function(path)
            local dir, x, y = path:match("^media/maps/(.+)/(%-?%d+)_(%-?%d+)%.lotheader$")
            if not dir then return false end
            local owns = physical[dir:lower()]
            return type(owns) == "function" and owns(tonumber(x), tonumber(y)) or owns == true
        end,
    }, { __index = _G })
    local source = opts.rawLimit and source:gsub("local MAX_RAW_SEGMENTS = %d+", "local MAX_RAW_SEGMENTS = " .. opts.rawLimit, 1) or source
    if setfenv then
        local chunk = assert(compile(source, "road-source-world"))
        setfenv(chunk, env); chunk()
    else
        assert(load(source, "road-source-world", "t", env))()
    end
    env.MinidoracatMiniMapCore.navKickEngine({ mapAPI = { getStreetsAPI = function() return streetAPI end } })
    local graph, state, patchState, maxReads
    maxReads = 0
    for _ = 1, 10000 do
        local before = reads
        tick.fire()
        maxReads = math.max(maxReads, reads - before)
        graph, state, patchState = env.MinidoracatMiniMapAPI.getNavGraph()
        if state == "ready" or state == "failed" then break end
    end
    assert(state == "ready", "usable source roads must build: " .. tostring(state) .. " " .. table.concat(prints, " | "))
    assert(maxReads <= 48, "source certification must stay in the extraction budget")
    local api = env.MinidoracatMiniMapAPI
    local route, routeState = api.requestRoute(0, opts.qx or 55, opts.qy or 150)
    assert(route and routeState == "ok", "source graph must remain queryable")
    return route, patchState, graph, api, prints, env.MinidoracatMiniMapCore
end
local physical = { [canonical:lower()] = true }
local function direct(route, label)
    assert(math.abs(route.len - 50) < 0.01 and route.snapDist < 0.01 and math.abs(route.ex - 55) < 0.01,
        label .. ": missing road patch should connect the 50-square route")
end
local baseline, baselinePatch = world({ { dir = canonical, rows = official } }, { canonical }, physical)
assert(baselinePatch == "applied"); direct(baseline, "vanilla")
local carrier = "Unrelated Language Carrier"
local translated = copyRows(official, "Translated ")
local named, namedPatch = world({ { dir = carrier, rows = translated } }, { carrier, canonical }, physical)
assert(namedPatch == "applied", "a complete named translation source must receive road patches")
direct(named, "named translated source")
local unknown, unknownPatch = world({ { dir = carrier, rows = translated } }, { canonical }, physical)
assert(unknownPatch == "applied", "a complete by-index translation source must receive road patches")
direct(unknown, "unknown translated source")
local mixedCase, mixedCasePatch = world({ { dir = canonical, rows = official } }, { "muldraugh, ky" }, physical)
assert(mixedCasePatch == "applied"); direct(mixedCase, "case-insensitive source identity")
local doubled, doubledPatch = world({ { dir = carrier, rows = translated }, { dir = canonical, rows = official } },
    { carrier, canonical }, physical)
assert(doubledPatch == "applied"); direct(doubled, "two complete copies")
local reverseCopies, reversePatch = world({ { dir = canonical, rows = official }, { dir = carrier, rows = translated } },
    { canonical, carrier }, physical)
assert(reversePatch == "applied"); direct(reverseCopies, "official before translated copy")

-- Separate incomplete sources cannot assemble a false certificate by union.
local partial, partialPatch = world({ { dir = "Part A", rows = { official[1] } },
    { dir = "Part B", rows = { official[2], official[3] } } }, { canonical }, physical)
assert(partialPatch == "raw" and partial.len > 500, "partial source union cannot certify the official dataset")
local drifted = copyRows(official, "Changed ")
drifted[1].width = 9
local drift, driftPatch = world({ { dir = carrier, rows = drifted } }, { carrier, canonical }, physical)
assert(driftPatch == "raw" and drift.len > 500, "geometry/width drift must preserve raw roads rather than force a patch")
local physicalCopy, physicalPatch = world({ { dir = "Physical Map", rows = translated } },
    { "Physical Map", canonical }, { [canonical:lower()] = true, ["physical map"] = true })
assert(physicalPatch == "raw" and physicalCopy.len > 500, "a real map copying official geometry is not a translation carrier")

local extra = copyRows(official)
extra[#extra + 1] = { name = "Custom Road", width = 8, pts = { 1000, 1000, 1100, 1000 } }
local extraRoute, extraPatch = world({ { dir = carrier, rows = extra } }, { carrier, canonical }, physical)
assert(extraPatch == "raw" and extraRoute.len > 500, "a modified superset is not certified as an official copy")
local withShort = copyRows(official)
withShort[#withShort + 1] = { name = "Incomplete Road", width = 8, pts = {} }
local shortRoute, shortPatch = world({ { dir = carrier, rows = withShort } }, { carrier, canonical }, physical)
assert(shortPatch == "raw" and shortRoute.len > 500, "incomplete records cannot strengthen source evidence")
local noOfficial, noOfficialPatch = world({ { dir = carrier, rows = translated } }, { carrier }, physical)
assert(noOfficialPatch == "raw" and noOfficial.len > 500, "a total-conversion world must not borrow an inactive official source")

-- A carrier must not resurrect vanilla roads or added links under a winning map.
local replacement = { { name = "Replacement Road", width = 8, pts = { 0, 100, 60, 100 } } }
local covered, coveredPatch = world({ { dir = "Override", rows = replacement }, { dir = carrier, rows = translated } },
    { "Override", carrier, canonical }, {
        [canonical:lower()] = true,
        override = function(x, y) return x >= 0 and x <= 1 and y >= 0 and y <= 1 end,
    })
assert(coveredPatch == "applied", "unrelated map overrides do not invalidate source geometry certification")
assert(covered.snapDist >= 49, "the winning physical map must mask both carrier roads and generated links")

-- 舊版官方幾何（翻譯載體帶上一版 streets.xml）：patch.legacy 把舊指紋換算回現行街道。
-- Long Way 現行走 y=500；上一版多一個點、沿 y≈480-490 走（點數不同，去重簽名也不同，
-- 同 42.21 Oak St 的真實情形）。認證整包通過才換成現行點列，否則原樣保留。
local LEGACY_PTS = { 0, 150, 0, 480, 30, 490, 60, 480, 60, 150 }
local legacyWay = { name = "Long Way", width = 8, pts = LEGACY_PTS }
patch.legacyCount, patch.legacy = 1, { [nav.fingerprintKey(legacyWay)] = { width = 8, pts = official[3].pts } }
local function legacyRows(prefix)
    local rows = copyRows(official, prefix)
    local pts = {}
    for i, value in ipairs(LEGACY_PTS) do pts[i] = value end
    rows[3] = { name = (prefix or "") .. "Long Way", width = 8, pts = pts }
    return rows
end
-- (30,481) 離舊線約 8.5、離現行 y=500 約 19：終點落在 500 才代表舊線已不在路網裡。
local function endsOnCurrentLongWay(api, label)
    local r = assert(api.requestRoute(0, 30, 481), label .. ": route to the Long Way")
    assert(math.abs(r.ey - 500) < 0.01, label .. ": only the current y=500 Long Way remains, got ey=" .. tostring(r.ey))
end
local stale = legacyRows("Translated ")
local legacyNamed, legacyNamedPatch, _, legacyNamedApi, legacyPrints = world({ { dir = carrier, rows = stale } },
    { carrier, canonical }, physical)
assert(legacyNamedPatch == "applied", "a previous-build carrier must certify through legacy geometry")
direct(legacyNamed, "legacy named carrier")
endsOnCurrentLongWay(legacyNamedApi, "legacy named carrier")
assert(table.concat(legacyPrints, "\n"):find("upgrading 1 previous%-official"), "legacy upgrade is logged")
local legacyUnknown, legacyUnknownPatch, _, legacyUnknownApi = world({ { dir = carrier, rows = stale } }, { canonical }, physical)
assert(legacyUnknownPatch == "applied", "a by-index previous-build carrier must certify")
direct(legacyUnknown, "legacy by-index carrier"); endsOnCurrentLongWay(legacyUnknownApi, "legacy by-index carrier")
-- 官方與舊版載體同時載入（任一順序）：換算後重複的那條丟棄，不得讓 patch 見到同指紋兩次。
for _, order in ipairs({
    { { dir = carrier, rows = stale }, { dir = canonical, rows = official } },
    { { dir = canonical, rows = official }, { dir = carrier, rows = stale } },
}) do
    local both, bothPatch, _, bothApi = world(order, { order[1].dir, order[2].dir }, physical)
    assert(bothPatch == "applied", "official + previous-build carrier (" .. order[1].dir .. " first) must stay applied")
    direct(both, "official + legacy carrier"); endsOnCurrentLongWay(bothApi, "official + legacy carrier")
end
-- 容器沒整包通過就保留原始資料：舊版街先被記下待升級，之後才遇到不符的街，也不得換（fail closed）。
local staleSuperset = legacyRows("Translated ")
staleSuperset[#staleSuperset + 1] = { name = "Custom Road", width = 8, pts = { 1000, 1000, 1100, 1000 } }
local _, staleSupersetPatch, _, staleSupersetApi = world({ { dir = carrier, rows = staleSuperset } },
    { carrier, canonical }, physical)
assert(staleSupersetPatch == "raw", "a previous-build carrier with extra roads must stay raw")
assert(math.abs(staleSupersetApi.requestRoute(0, 30, 481).ey - 500) > 1, "uncertified carrier keeps its raw legacy geometry")
local _, stalePhysicalPatch = world({ { dir = "Physical Map", rows = stale } },
    { "Physical Map", canonical }, { [canonical:lower()] = true, ["physical map"] = true })
assert(stalePhysicalPatch == "raw", "legacy aliases do not turn a real map into a carrier")
local goodLegacy = patch.legacy
patch.legacy = { [nav.fingerprintKey(legacyWay)] = { width = 8, pts = { 0, 150, 0, 490, 60, 490, 60, 150 } } }
local _, corruptPatch = world({ { dir = carrier, rows = stale } }, { carrier, canonical }, physical)
assert(corruptPatch == "raw", "a legacy entry that does not land on a current street fails closed")
patch.legacy = goodLegacy

-- 真資料：正式 RoadPatch 的 geometrySet 反建 42.21 官方街道，再把 legacy 兩條換回 42.20.4
-- 幾何＝統一漢化 v3.35 的載體內容，走完整正式抽取→認證→patch→建圖。
do
    dofile("MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/shared/MinidoracatMiniMapRoadPatches.lua")
    local real = MinidoracatMiniMapRoadPatches
    local function decode(member)
        local geometry, widthQ = member:match("^(.-)|w:(%-?%d+)$")
        local pts, field = {}, 0
        for token in geometry:gmatch("[^:]+") do
            field = field + 1
            if field > 1 then pts[#pts + 1] = assert(tonumber(token)) / 2 end
        end
        return pts, tonumber(widthQ) / 2
    end
    local legacyOf = {}
    for old, entry in pairs(real.legacy) do legacyOf[nav.fingerprintKey(entry)] = old end
    local rows, swapped = {}, 0
    for member in pairs(real.geometrySet) do
        local pts, width = decode(legacyOf[member] or member)
        if legacyOf[member] then swapped = swapped + 1 end
        rows[#rows + 1] = { name = "中文街名 " .. #rows, width = width, pts = pts }
    end
    -- Branch Line（42.21 起歸鐵路、不在 geometrySet）：載體裡是中文名，只能靠首點簽名剔除，
    -- 漏剔就多一條未知街道、整包認證失敗。
    rows[#rows + 1] = { name = "旧马尔德劳车站支线", width = 3, pts = { 11899, 10640, 11874.5, 10615.5, 11874.5, 10480.5,
        11815.5, 10421.5, 11390.5, 10421.5, 11022.5, 10053.5, 11022.5, 9748, 11035.5, 9735, 11035.5, 9587, 11054, 9568.5,
        11098, 9568.5, 11102.5, 9564, 11102.5, 9257, 11102.5, 9123, 11147, 9078.5, 11547, 9078.5, 11575, 9050.5,
        12062, 9050.5, 12105, 9007.5 } }
    assert(swapped == real.legacyCount and swapped == 2, "real carrier carries both 42.20.4 legacy streets")
    -- 玩家站在 42.21 Flaherty Road 新線（x=8104）；舊線在 x=8106。
    local route, realPatch = world({ { dir = "Riverside, KY", rows = rows } }, { "Riverside, KY", canonical }, physical,
        { patch = real, px = 8104, py = 11170, qx = 8104, qy = 11190 })
    assert(realPatch == "applied", "統一漢化 v3.35 內容的載體必須套上正式 RoadPatch")
    assert(route.snapDist < 0.01 and math.abs(route.sx - 8104) < 0.01,
        "Flaherty Road uses the 42.21 alignment after the legacy upgrade, snap=" .. tostring(route.snapDist))
end

-- 地圖 MOD 帶了一條和原版同簽名（點數＋首尾座標）的路：兩條都要在。MOD 自己佔用的 300 格畫 MOD 的，
-- 其他格畫原版的；RoadPatch 照樣整包套上。只留 MOD 那條＝補丁整包失效（卡 #560）；只留原版＝MOD 的格斷路。
local function lotSet(spec) -- "x:y1-y2 ..."＝目錄裡真正有的 256 格 lotheader
    local set = {}
    for x, y1, y2 in spec:gmatch("(%d+):(%d+)%-(%d+)") do
        for y = tonumber(y1), tonumber(y2) do set[tonumber(x) * 1000 + y] = true end
    end
    return function(x, y) return set[x * 1000 + y] == true end
end
local function ownsCell(lots, x, y) -- 同 makeWinnerOf 的 hasStreetCell
    local lx, ly = math.floor(math.floor(x / 300) * 300 / 256), math.floor(math.floor(y / 300) * 300 / 256)
    return lots(lx, ly) and lots(lx + 1, ly + 1)
end
local function polylineLength(pts)
    local len = 0
    for i = 1, #pts - 2, 2 do len = len + math.sqrt((pts[i + 2] - pts[i]) ^ 2 + (pts[i + 3] - pts[i + 1]) ^ 2) end
    return len
end
-- 每一段只由該格的主人畫，原版那幾段帶得到 RoadPatch 的路面：回傳 MOD 與原版各畫了幾段。
local function assertCellOwners(graph, lots, copyName, officialName, label, surface)
    local copies, officials = 0, 0
    for s = 1, graph.segCount do
        local name = graph.sName[s]
        if name == copyName or name == officialName then
            local mx, my = (graph.sx1[s] + graph.sx2[s]) / 2, (graph.sy1[s] + graph.sy2[s]) / 2
            local owned = ownsCell(lots, mx, my)
            assert(owned == (name == copyName), string.format("%s: (%.1f,%.1f) is drawn by %s", label, mx, my, name))
            if name == copyName then
                copies = copies + 1
            else
                officials = officials + 1
                assert(graph.sSurface[s] == surface, label .. ": road patch metadata on " .. name .. ", got " .. tostring(graph.sSurface[s]))
            end
        end
    end
    return copies, officials
end
-- 畫到 (x,y) 的街名，逗號相接；沒有路是空字串，同一點畫兩份會出現兩個名字。RoadPatch 加的線沒有名字，記 "+"。
local function roadsAt(graph, x, y)
    local names = {}
    for s = 1, graph.segCount do
        local x1, y1, x2, y2 = graph.sx1[s], graph.sy1[s], graph.sx2[s], graph.sy2[s]
        local dx, dy = x2 - x1, y2 - y1
        local t = ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy)
        if t > 0 and t <= 1 and math.abs(x1 + dx * t - x) < 0.01 and math.abs(y1 + dy * t - y) < 0.01 then
            names[#names + 1] = graph.sName[s] ~= "" and graph.sName[s] or "+"
        end
    end
    return table.concat(names, ",")
end
local function dist2To(graph, x, y) -- 離最近的路多遠（平方）
    local best = math.huge
    for s = 1, graph.segCount do
        local x1, y1, dx, dy = graph.sx1[s], graph.sy1[s], graph.sx2[s] - graph.sx1[s], graph.sy2[s] - graph.sy1[s]
        local t = math.max(0, math.min(1, ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy)))
        best = math.min(best, (x1 + dx * t - x) ^ 2 + (y1 + dy * t - y) ^ 2)
    end
    return best
end
local function rowsNamed(core, name)
    local n = 0
    for _, row in ipairs(core.navStreetIndex()) do if row.name == name then n = n + 1 end end
    return n
end
do
    local real = MinidoracatMiniMapRoadPatches
    local rows, byKey = {}, {}
    for member in pairs(real.geometrySet) do
        local pts = {}
        for token in member:match("^%d+:(.-)|"):gmatch("[^:]+") do pts[#pts + 1] = tonumber(token) / 2 end
        rows[#rows + 1] = { name = "Vanilla " .. #rows, width = tonumber(member:match("|w:(%d+)$")) / 2, pts = pts }
        byKey[member] = rows[#rows]
    end
    -- 地圖包 2026-12-24 的真補路與作者真正的 lotheader；WILDSTEEL 是反轉點序之前的版本。
    local MAPS = {
        { dir = "Coryerdon", lots = "28:22-23 29:22-23 30:22-26 31:22-26 32:22-28 33:22-28 34:22-28 35:22-28 36:22-25 37:22-25 38:22-25 39:22-26 40:22-26 41:22-26", rows = {
            { name = "Copy 04", width = 6, pts = { 10130, 6656, 10239, 6656, 10261, 6678, 10360, 6678 } },
        } },
        { dir = "DuoDuoCity", lots = "19:30-36 20:30-36 21:30-36 22:30-36 23:30-36 24:30-36 25:30-36", rows = {
            { name = "Copy 555", width = 4, pts = { 6440, 9000, 6440, 9102 } },
        } },
        { dir = "jibs", lots = "55:12-14 56:12-14", shared = true, rows = {
            { name = "Copy 04", width = 3, pts = { 13956, 3757.5, 14248, 3465.5 }, surface = "gravel" },
        } },
        { dir = "Kentucky Center Manor_Renovation_B42", lots = "31:37-38 32:37-38", rows = {
            { name = "Copy 03", width = 6, pts = { 8335.5, 9793, 8335.5, 9819.5, 8304.5, 9851, 8237, 9851 } },
        } },
        { dir = "taibeiroad", lots = "31:41-43 32:39-45 33:39-45 34:39-45 35:39-45", shared = true, rows = {
            { name = "Copy 22", width = 8, pts = { 8100, 10494, 8100, 11118, 8104, 11139.5, 8104, 11197 }, surface = "paved" },
            { name = "Copy 45", width = 8, pts = { 8110, 11275, 8333, 11275 } },
            { name = "Copy 52", width = 8, pts = { 8110, 11382, 8317.5, 11382, 8326.5, 11379, 8334, 11371.5, 8337, 11365.5, 8337, 11212 } },
        } },
        { dir = "Taylorsville", lots = "35:26-27 36:25-27 37:24-29 38:24-29 39:25-29 40:25-27", rows = {
            { name = "Copy 11", width = 6, pts = { 10130, 6656, 10239, 6656, 10261, 6678, 10360, 6678 } },
        } },
        -- 兩條的北端都伸出 y=5700 幾格，那一格不是作者的
        { dir = "WILDSTEEL", lots = "55:22-23 56:22-23 57:22-23", shared = true, rows = {
            { name = "Copy 03", width = 5, pts = { 14181, 5927, 14158.5, 5904, 14159, 5698.5 }, surface = "gravel" },
            { name = "Copy 04", width = 7, pts = { 14161, 5854, 14185, 5847, 14210.5, 5840, 14215, 5834, 14226.5, 5831.5, 14237.5, 5820, 14237.5, 5699 }, surface = "unknown" },
        } },
    }
    for _, map in ipairs(MAPS) do
        local lots = lotSet(map.lots)
        local world1 = { [canonical:lower()] = true, [map.dir:lower()] = lots }
        local first = map.rows[1].pts
        local route, state, graph, api, _, core = world({ { dir = map.dir, rows = map.rows, supplement = true }, { dir = canonical, rows = rows } },
            { map.dir, canonical }, world1,
            { patch = real, px = first[1], py = first[2], qx = first[#first - 1], qy = first[#first] })
        assert(state == "applied", map.dir .. ": a supplement road shaped like a vanilla road must not disable the road patch")
        assert(math.abs(route.len - polylineLength(first)) < 1, map.dir .. ": the shared road stays continuous, len=" .. route.len)
        local shared = 0
        for _, row in ipairs(map.rows) do
            local vanilla = assert(byKey[nav.fingerprintKey(row)], map.dir .. " fixture still matches a vanilla road")
            local copies, officials = assertCellOwners(graph, lots, row.name, vanilla.name, map.dir, row.surface)
            assert(copies > 0, map.dir .. ": the map keeps its own road inside its cells")
            if officials > 0 then shared = shared + 1 end
            assert(rowsNamed(core, row.name) == 1, map.dir .. ": the supplement road stays searchable once")
            assert(rowsNamed(core, vanilla.name) == (officials > 0 and 1 or 0), map.dir .. ": vanilla name is listed only where it is drawn")
        end
        assert((shared > 0) == (map.shared == true), map.dir .. ": vanilla part outside the map")
        local back = assert(api.requestRouteFrom(0, first[#first - 1], first[#first], first[1], first[2]), map.dir)
        assert(math.abs(back.len - route.len) < 0.01, map.dir .. ": the road drives the same both ways, back=" .. back.len)
    end

    -- 作者把原版 streets.xml 逐點抄進自己的地圖、地圖包再封掉檢查站（SecretZ 的 SZ_Checkpoint6）。
    local olin = { name = "Olin Road", width = 8, pts = { 5462, 5836, 6006.5, 5836, 6101.5, 5788, 6226.5, 5662.5, 6289.5, 5631, 6780, 5631, 6934, 5709, 7096, 5870 } }
    byKey[nav.fingerprintKey(olin)].name = "Olin Road"
    local szLots = lotSet("22:22-23 23:22-23")
    local cut = { [0] = { navCut = { 1, 3 }, expectedPoints = olin.pts, replacementPoints = { 5462, 5836, 5700, 5836, 5713.5, 5836, 5952, 5836, 5959, 5836, 6006.5, 5836,
        6101.5, 5788, 6226.5, 5662.5, 6289.5, 5631, 6780, 5631, 6934, 5709, 7096, 5870 } } }
    local szRoute, szState, szGraph, _, _, szCore = world({ { dir = "SZ_Checkpoint6", rows = { olin } }, { dir = canonical, rows = rows } },
        { "SZ_Checkpoint6", canonical }, { [canonical:lower()] = true, ["sz_checkpoint6"] = szLots },
        { patch = real, repairs = { ["SZ_Checkpoint6"] = cut }, px = 5720, py = 5836, qx = 5940, qy = 5836 })
    assert(szState == "applied", "an author copy of vanilla streets must not disable the road patch")
    assert(math.abs(szRoute.len - 220) < 1, "the checkpoint yard stays drivable")
    for _, gate in ipairs({ { 5700, 5713.5 }, { 5952, 5959 } }) do
        for s = 1, szGraph.segCount do
            if math.abs(szGraph.sy1[s] - 5836) < 1 and math.abs(szGraph.sy2[s] - 5836) < 1 then
                local lo, hi = math.min(szGraph.sx1[s], szGraph.sx2[s]), math.max(szGraph.sx1[s], szGraph.sx2[s])
                assert(math.min(hi, gate[2]) - math.max(lo, gate[1]) < 0.01,
                    string.format("the vanilla road reopens a blocked checkpoint: x %.2f..%.2f", lo, hi))
            end
        end
        assert(roadsAt(szGraph, gate[1] - 5, 5836) == (gate[1] == 5700 and "+" or "Olin Road")
            and roadsAt(szGraph, gate[2] + 5, 5836) == "Olin Road", "the road is there on both sides of the checkpoint at x=" .. gate[1])
    end
    assert(rowsNamed(szCore, "Olin Road") == 1, "one road with one name is one search row")
    -- 真的 KY-60：地圖的修正在格角附近偏 3 格，不能變成繞四千格
    local ky60 = { name = "KY-60", width = 17, pts = { 4338, 10179, 4571.5, 10646 } }
    assert(byKey[nav.fingerprintKey(ky60)], "fixture: KY-60 is in the vanilla file")
    local kyRoute, kyState = world({ { dir = "Town", rows = { ky60 } }, { dir = canonical, rows = rows } }, { "Town", canonical },
        { [canonical:lower()] = true, town = lotSet("17:41-41 18:42-42") }, { patch = real, px = 4380, py = 10263, qx = 4560, qy = 10623,
            repairs = { Town = { [0] = { expectedPoints = ky60.pts, replacementPoints = { 4338, 10179, 4500, 10500, 4571.5, 10646 } } } } })
    assert(kyState == "applied" and kyRoute and kyRoute.len < 410, "KY-60 still crosses the cell corner, len=" .. tostring(kyRoute and kyRoute.len))
    -- 只有原版街名有譯名時也是同一條路：列譯名那筆，原文名留作別名
    local _, _, _, _, _, cnCore = world({ { dir = "SZ_Checkpoint6", rows = { olin } }, { dir = canonical, rows = rows } },
        { "SZ_Checkpoint6", canonical }, { [canonical:lower()] = true, ["sz_checkpoint6"] = szLots },
        { patch = real, repairs = { ["SZ_Checkpoint6"] = cut }, px = 5720, py = 5836, qx = 5940, qy = 5836,
            displayName = function(original, dir) return dir == canonical and "CN " .. original or original end })
    assert(rowsNamed(cnCore, "CN Olin Road") == 1 and rowsNamed(cnCore, "Olin Road") == 0, "a translated vanilla name is still the same road")
end

-- 同簽名配對的邊界情形，用開頭那份 3 條街的小路網：Long Way 走街道格 (0,0) 與 (0,1)，格界在 y=300。
do
    local lower, upper = lotSet("0:1-1 1:2-2"), lotSet("0:0-0 1:1-1") -- 只佔街道格 (0,1)／(0,0)
    local town, city = "Town", "City"
    local function longWay(name, extra)
        local row = { name = name, width = 8, pts = { 0, 150, 0, 500, 60, 500, 60, 150 } }
        for k, v in pairs(extra or {}) do row[k] = v end
        return { row }
    end
    local vanilla = { dir = canonical, rows = official }
    local complete = { dir = carrier, rows = translated }
    local townCopy = { dir = town, rows = longWay("Town Way") }
    local function phys(maps)
        local p = { [canonical:lower()] = true }
        for dir, lots in pairs(maps or {}) do p[dir:lower()] = lots end
        return p
    end
    -- 上半（y=250）與下半（y=400）各由誰畫、共幾份；route＝(0,280)→(60,400)，跨過格界走 y=500 是 380 格。
    local function check(label, sources, dirs, maps, want, opts)
        opts = opts or {}
        opts.px, opts.py, opts.qx, opts.qy = 0, 280, 60, 400
        local route, state, graph, api, prints, core = world(sources, dirs, phys(maps), opts)
        assert(state == want[1], label .. ": road patch " .. state)
        for i, y in ipairs({ 250, 400 }) do
            for _, x in ipairs({ 0, 60 }) do
                local got = roadsAt(graph, x, y)
                assert(got == want[i + 1], string.format("%s: (%d,%d) is drawn by [%s], want [%s]", label, x, y, got, want[i + 1]))
            end
        end
        if not want.cut then assert(math.abs(route.len - 380) < 0.01, label .. ": continuous road, len=" .. route.len) end
        return graph, core, prints, route, api
    end
    local function name(prefix) return prefix .. "Long Way" end
    local owned = { [town] = lower }

    check("map, vanilla", { townCopy, vanilla }, { town, canonical }, owned, { "applied", "Long Way", "Town Way" })
    -- 翻譯載體：有沒有原版容器、排在地圖前後、有沒有目錄名，結果都一樣
    for _, case in ipairs({
        { "carrier, map, vanilla", { complete, townCopy, vanilla }, { carrier, town, canonical }, "Translated Long Way" },
        { "map, carrier, vanilla", { townCopy, complete, vanilla }, { town, carrier, canonical }, "Translated Long Way" },
        { "map, carrier", { townCopy, complete }, { town, carrier, canonical }, "Translated Long Way" },
        { "carrier, map", { complete, townCopy }, { carrier, town, canonical }, "Translated Long Way" },
        { "map, by-index carrier", { townCopy, complete }, { town, canonical }, "Translated Long Way" },
        -- 舊版幾何的載體：換算成現行點列以後才撞上地圖的副本
        { "map, legacy carrier", { townCopy, { dir = carrier, rows = stale } }, { town, carrier, canonical }, "Translated Long Way" },
        { "legacy carrier, map", { { dir = carrier, rows = stale }, townCopy }, { carrier, town, canonical }, "Translated Long Way" },
        { "map, legacy carrier, vanilla", { townCopy, { dir = carrier, rows = stale }, vanilla }, { town, carrier, canonical }, "Translated Long Way" },
    }) do
        check(case[1], case[2], case[3], owned, { "applied", case[4], "Town Way" })
        -- 地圖一格也沒佔：它的副本沒有用處，只留官方那份
        check(case[1] .. ", map owns nothing", case[2], case[3], nil, { "applied", case[4], case[4] })
    end

    -- 兩個都沒有目錄名的載體不是同一張圖：完整那份不得被當成重複的列丟掉
    check("two unnamed carriers", { { dir = "Part", rows = { translated[3] } }, complete }, { canonical }, nil,
        { "applied", "Translated Long Way", "Translated Long Way" })

    -- 沒有原版、載體又不完整：認證失敗就照舊先到先贏，不得把第二份放進來，地圖封掉的路段不得復活
    local blocked = { repairs = { [town] = { [0] = { navCut = { 1 }, expectedPoints = official[3].pts } } } }
    for label, rows in pairs({ ["drift first"] = drifted, ["extra last"] = extra }) do
        local graph = check("map, incomplete carrier (" .. label .. ")", { townCopy, { dir = carrier, rows = rows } },
            { town, carrier, canonical }, owned, { "raw", "Town Way", "Town Way", cut = true }, blocked)
        assert(roadsAt(graph, 30, 500) == "", "a section the map closed stays closed")
    end
    -- 有原版容器時，不完整的載體整份讓給原版；街名仍用載體的譯名，原文名留作別名，搜尋一列
    local _, core = check("incomplete carrier, vanilla", { { dir = carrier, rows = copyRows(extra, "Local ") }, vanilla },
        { carrier, canonical }, nil, { "applied", name("Local "), name("Local ") })
    for _, row in ipairs(core.navStreetIndex()) do
        if row.name == "Local Long Way" then
            assert(row.sourceDir == canonical and row.originalLow == "long way", "translated name keeps the official original name")
        end
    end
    assert(rowsNamed(core, "Local Long Way") == 1 and rowsNamed(core, "Long Way") == 0, "one search row per road")
    -- 原版先到、過時的載體後到：載體用不上，街名也不換（和修正前相同）
    check("vanilla, incomplete carrier", { vanilla, { dir = carrier, rows = copyRows(drifted, "Local ") } }, { canonical, carrier }, nil, { "applied", "Long Way", "Long Way" })

    -- 兩張地圖各佔一格、第三張圖蓋住、原版缺對角 lot
    local cityCopy = { dir = city, rows = longWay("City Way") }
    for _, order in ipairs({ { townCopy, cityCopy, vanilla }, { cityCopy, townCopy, vanilla }, { vanilla, cityCopy, townCopy } }) do
        check("two maps", order, { order[1].dir, order[2].dir, order[3].dir }, { [town] = lower, [city] = upper },
            order[1] == vanilla and { "applied", "Long Way", "Long Way" } or { "applied", "City Way", "Town Way" })
    end
    check("a third map without its own version", { townCopy, vanilla }, { "Shadow", town, canonical },
        { [town] = upper, Shadow = lower }, { "applied", "Town Way", "Town Way" })
    check("third map hides vanilla, copy owns nothing", { townCopy, vanilla }, { "Shadow", town, canonical },
        { Shadow = lower }, { "applied", "Town Way", "", cut = true }) -- 路是原版的（被第三張圖裁掉），名稱沿用先到那份
    check("third map hides the carrier, copy owns nothing", { complete, { dir = town, rows = townCopy.rows, supplement = true }, vanilla }, { "Shadow", carrier, town, canonical },
        { Shadow = lower }, { "applied", "Translated Long Way", "", cut = true })
    check("vanilla lacks the diagonal lot", { townCopy, vanilla }, { town, canonical },
        { [town] = lower, [canonical] = upper }, { "applied", "Long Way", "Town Way" })
    check("nobody owns the cell", { townCopy, vanilla }, { town, canonical },
        { [town] = upper, [canonical] = upper }, { "applied", "Town Way", "Long Way" })

    -- 頭尾相同、中間不同（作者改過的那一段、舊版本的原版路）：地圖自己的格子照它的，其他地方照原版；載體排哪裡都一樣
    local other = longWay("Other Way"); other[1].pts = { 0, 150, 0, 420, 60, 420, 60, 150 }
    local otherMap = { dir = town, rows = other }
    local partial = { dir = carrier, rows = { translated[3] } }
    for label, order in pairs({ ["map, vanilla"] = { otherMap, vanilla }, ["map, carrier, vanilla"] = { otherMap, complete, vanilla },
        ["carrier, map, vanilla"] = { complete, otherMap, vanilla }, ["part of a carrier, map, vanilla"] = { partial, otherMap, vanilla } }) do
        local dirs = {}
        for i, entry in ipairs(order) do dirs[i] = entry.dir end
        for _, owner in ipairs({ true, false }) do
            local route, state, graph = world(order, dirs, phys(owner and owned or nil), { px = 0, py = 280, qx = 60, qy = 400 })
            assert(state == "applied", label .. ": road patch " .. state)
            assert(roadsAt(graph, 30, 420) == (owner and "Other Way" or "") and (roadsAt(graph, 30, 500) == "") == owner,
                label .. ": the ground owner decides the shape")
            assert(math.abs(route.len - (owner and 220 or 380)) < 0.01, label .. ": continuous, len=" .. route.len)
        end
    end

    -- 兩張圖帶同一條改過的路：照舊只收第一張的
    local _, _, _, _, _, twoCore = world({ { dir = city, rows = { { name = "Other City", width = 8, pts = other[1].pts } } }, otherMap, vanilla },
        { city, town, canonical }, phys({ [city] = lower, [town] = lower }), nil)
    assert(rowsNamed(twoCore, "Other City") == 1 and rowsNamed(twoCore, "Other Way") == 0, "the same changed road is kept once")

    -- 地圖的修正讓交接點偏了一點：兩個版本仍接得起來（完全對不上才算斷）
    local straight = { name = "Straight", width = 8, pts = { 120, 100, 480, 100 } }
    local eastCell = { [town] = lotSet("1:0-0 2:1-1") }
    local function crossBorder(label, copyPts, repair, vanillaPts)
        local rows = { { name = "Straight", width = 8, pts = vanillaPts or straight.pts } }
        local own = { schemaVersion = 1, tag = "straight", targetSrc = canonical, geometryCount = 1,
            geometrySet = { [nav.fingerprintKey(rows[1])] = "official:1" }, removeCount = 0, remove = {}, widthCount = 0, width = {},
            surfaceCount = 0, surface = {}, addCount = 0, add = {}, bridgeCount = 0, bridge = {} }
        local route, state = world({ { dir = town, rows = { { name = "Town Way", width = 8, pts = copyPts } } }, { dir = canonical, rows = rows } },
            { town, canonical }, phys(eastCell), { patch = own, px = 125, py = 100, qx = 475, qy = 100,
                repairs = repair and { [town] = { [0] = { expectedPoints = copyPts, replacementPoints = repair } } } or nil })
        assert(state == "applied", label .. ": road patch " .. state)
        assert(route and math.abs(route.len - 350) < 3, label .. ": the road still crosses the border, len=" .. tostring(route and route.len))
    end
    -- 容差看兩側的寬度，不看誰先到；差到吸附不了就讓兩條各走各的，不能把原本通的路切斷
    local function reach(order, map, vanillaPts, repair, at)
        at = at or {} -- side＝地圖的另一條路；lots＝地圖佔的格；fromX／fromY／toX／toY＝問路的兩端，預設整條路；shadow＝只佔地的圖；
                      -- remove＝原版自己刪掉的段；city＝第二張圖帶的同一條路
        local rows = { { name = "Straight", width = at.width or 8, pts = vanillaPts } }
        local own = { schemaVersion = 1, tag = "straight", targetSrc = canonical, geometryCount = 1,
            geometrySet = { [nav.fingerprintKey(rows[1])] = "official:1" }, removeCount = at.remove and (at.removeCount or 1) or 0, remove = type(at.remove) == "table" and at.remove or { at.remove }, widthCount = 0, width = {},
            surfaceCount = 0, surface = {}, addCount = 0, add = {}, bridgeCount = 0, bridge = {} }
        local sources, dirs = {}, {}
        for i, dir in ipairs(order) do
            sources[i], dirs[i] = { dir = dir, rows = dir == town and { map, at.side } or rows }, dir
        end
        if at.shadow then table.insert(dirs, 1, at.shadow) end -- 只佔地、沒帶路的圖
        for i = #sources, 1, -1 do
            if at.city and dirs[i] == town then
                table.insert(sources, i + 1, { dir = city, rows = { at.city } })
                table.insert(dirs, i + 1, city)
            end
        end
        local route, state, graph, _, _, core = world(sources, dirs, phys(at.lots or eastCell), { patch = own, px = at.fromX or vanillaPts[1], py = at.fromY or vanillaPts[2], qx = at.toX or vanillaPts[#vanillaPts - 1],
            qy = at.toY or vanillaPts[#vanillaPts], repairs = repair and { [town] = { [0] = repair } } or nil })
        assert(state == "applied", "road patch " .. state)
        for _, row in ipairs(core.navStreetIndex()) do -- 搜尋結果的位置要在實際有路的地方，不能落在封掉的那段（格界上兩個版本接起來會偏幾格）
            assert(dist2To(graph, row.x, row.y) < 25, "search result off the road: " .. row.name .. " " .. row.x .. "," .. row.y)
        end
        return route, graph, core
    end
    local function linked(graph, x1, y1, x2, y2) -- 圖上兩個節點之間有沒有路
        local function key(x, y) return math.floor(x * 2 + 0.5) .. "," .. math.floor(y * 2 + 0.5) end -- 同 quantKey：0.5 格內是同一點
        local seen, grew = { [key(x1, y1)] = true }, true
        while grew do
            grew = false
            for s = 1, graph.segCount do
                local a, c = key(graph.sx1[s], graph.sy1[s]), key(graph.sx2[s], graph.sy2[s])
                if (seen[a] or seen[c]) and not (seen[a] and seen[c]) then seen[a], seen[c], grew = true, true, true end
            end
        end
        return seen[key(x2, y2)] == true
    end
    local orders = { { town, canonical }, { town, carrier, canonical }, { carrier, town, canonical } }
    for i, order in ipairs(orders) do
        local route = reach(order, { name = "Town Way", width = 4, pts = { 100, 100, 500, 100 } }, { 100, 100, 500, 100 },
            { expectedPoints = { 100, 100, 500, 100 }, replacementPoints = { 100, 100, 300, 109, 500, 100 } })
        assert(route and route.snapDist < 0.01 and route.len < 415, "nine cells apart, widths 8 and 4, order " .. i)
        route = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 350, 200, 500, 100 } }, { 100, 100, 350, 100, 500, 100 })
        assert(route and route.snapDist < 0.01, "a road with another shape stays whole, order " .. i)
        -- 來回折三趟的路：第一趟被地圖封掉，不能從格界接到旁邊那兩趟
        local lanes = { 100, 100, 480, 100, 480, 105, 100, 105, 100, 110, 480, 110 }
        local _, graph = reach(order, { name = "Town Way", width = 8, pts = lanes }, lanes, { expectedPoints = lanes, navCut = { 1 },
            replacementPoints = { 100, 100, 300, 100, 330, 100, 480, 100, 480, 105, 100, 105, 100, 110, 480, 110 } })
        assert(roadsAt(graph, 300, 102) == "" and roadsAt(graph, 300, 108) == "", "a closed lane must not jump to the lane beside it, order " .. i)
        for y = 105, 110, 5 do
            assert(roadsAt(graph, 299, y) == "Straight" and roadsAt(graph, 301, y) == "Town Way", "open lane " .. y .. " still crosses, order " .. i)
        end
        -- 地圖的修正在格界差了 80 格：兩邊的地本來就不相連，不憑空拉一條橫線
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 350, 100, 500, 100 } }, { 100, 100, 350, 100, 500, 100 },
            { expectedPoints = { 100, 100, 350, 100, 500, 100 }, replacementPoints = { 100, 100, 350, 200, 500, 100 } }, { toX = 250 })
        assert(roadsAt(graph, 300, 140) == "", "no road is invented across 80 cells, order " .. i)
        -- 地圖的修正讓斜路從格角的另一側擦過（多穿過或少穿過一格）：差 2 格仍接得起來；封掉的照樣不接
        local corner = { lots = { [town] = lotSet("1:1-1 2:2-2") } }
        for _, pts in ipairs({ { 100, 100, 500, 500 }, { 100, 99, 500, 499 }, { 100, 101, 500, 501 }, { 500, 500, 100, 100 } }) do
            local bentPts = { pts[1], pts[2], 300, 302, pts[3], pts[4] }
            route = reach(order, { name = "Town Way", width = 8, pts = pts }, pts, { expectedPoints = pts, replacementPoints = bentPts }, corner)
            assert(route and route.snapDist < 0.01 and route.len < 575, "two cells apart at a cell corner, from " .. pts[1] .. "," .. pts[2] .. ", order " .. i)
        end
        for _, cut in ipairs({ false, { 1 } }) do
            _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 500, 500 } }, { 100, 100, 500, 500 }, { expectedPoints = { 100, 100, 500, 500 },
                replacementPoints = { 100, 100, 300, 302, 305, 307, 500, 500 }, navCut = cut or nil },
                { lots = corner.lots, toX = 250, toY = 250 })
            assert(linked(graph, 100, 100, 500, 500) == not cut, "a section closed at a cell corner stays closed, order " .. i)
        end
        -- 地圖的修正讓路多穿過一次格界、或整條避開自己的地：兩個版本換手的地方對不上，不能硬拼，地圖那條照舊整條畫
        for _, case in ipairs({
            { { 100, 298, 350, 298, 500, 298 }, { 100, 298, 150, 303, 200, 298, 300, 295, 350, 298, 500, 298 }, "1:0-0 2:1-1 0:1-1 1:2-2" },
            { { 458, 139, 301, 293, 301, 331 }, { 458, 139, 301, 293, 299, 320, 301, 331 }, "0:0-0 1:1-1 2:2-2" },
            { { 129, 497, 294, 303, 464, 97 }, { 129, 497, 294, 308, 464, 97 }, "0:0-0 1:1-1" },
        }) do
            local pts, map = case[1], case[2]
            _, graph = reach(order, { name = "Town Way", width = 8, pts = pts }, pts, { expectedPoints = pts, replacementPoints = map },
                { lots = { [town] = lotSet(case[3]) } })
            assert(linked(graph, pts[1], pts[2], pts[#pts - 1], pts[#pts]), "a road that wanders over the border stays whole, from " .. pts[1] .. ", order " .. i)
        end
        -- 換手的次數和位置都對得上，但那塊地被別張圖佔走：一樣不能硬拼
        local slide = { 100, 297, 500, 297 }
        _, graph = reach(order, { name = "Town Way", width = 1, pts = slide }, slide, { expectedPoints = slide, replacementPoints = { 100, 297, 300, 306.3, 500, 306.3 } },
            { lots = { [town] = lotSet("1:0-2 2:1-2"), Shadow = lotSet("1:0-0 2:1-1") }, shadow = "Shadow" })
        assert(linked(graph, 100, 297, 500, 306.3), "the same number of hand-overs onto other ground, order " .. i)
        -- 換手的位置相同、換到的圖不同：原版那段在別張圖的地上被裁掉，地圖那段改走原版的地，拼起來兩邊都不畫
        local rim = { 100, 300, 800, 300 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = rim }, rim, { expectedPoints = rim, replacementPoints = { 100, 300, 300, 300, 450, 299, 600, 300, 800, 300 } },
            { lots = { [town] = lotSet("0:1-2 1:1-2 2:1-2 3:1-2"), Shadow = lotSet("1:1-2 2:1-2") }, shadow = "Shadow" })
        assert(linked(graph, 100, 300, 800, 300), "hand-overs at the same spots to another owner, order " .. i)
        -- 各畫各的時候，這塊地的主人封掉的路段，另一個版本也不能在旁邊畫：原版自己刪的、地圖封的（原版缺對角 lot 時會畫到
        -- 地圖的地上）、再多一張圖帶同一條路。封在哪一塊地、差一格，都不影響
        local kept = { 100, 100, 160, 100, 220, 100, 500, 100 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = kept }, kept, { expectedPoints = kept, replacementPoints = { 100, 100, 160, 100, 220, 100, 300, 101, 500, 100 } },
            { remove = "official:1:1", toX = 150 })
        assert(roadsAt(graph, 190, 100) == "" and roadsAt(graph, 130, 100) ~= "" and roadsAt(graph, 260, 100) ~= "" and not linked(graph, 100, 100, 500, 100),
            "a road the patch removed is not redrawn by the map's copy, order " .. i)
        local own = { { 100, 100, 300, 101, 380, 100, 420, 100, 500, 100 }, { 100, 100, 380, 100, 420, 100, 500, 100 } }
        for at, map in ipairs(own) do
            for _, lots in ipairs({ { [town] = lotSet("1:0-0 2:1-1"), [city] = lotSet("1:0-0 2:1-1"), [canonical] = lotSet("0:0-0 1:1-1") },
                { [town] = lotSet("1:0-0 2:1-1"), [city] = lotSet("1:0-0 2:1-1") } }) do
                _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 350, 100, 500, 100 } }, { 100, 100, 350, 100, 500, 100 },
                    { expectedPoints = { 100, 100, 350, 100, 500, 100 }, replacementPoints = map, navCut = { at == 1 and 2 or 1 } },
                    { lots = lots, toX = 250, city = at == 2 and { name = "City Way", width = 8, pts = { 100, 100, 350, 101, 500, 100 } } or nil })
                assert(roadsAt(graph, 400, 100) == "" and roadsAt(graph, 450, 100) ~= "" and not linked(graph, 100, 100, 500, 100),
                    "a road the map closed is not redrawn by the vanilla one, case " .. at .. ", order " .. i)
            end
        end
        -- 地圖改道後橫越被刪的路段：那是另一條路，照畫；多一個共線的點也一樣
        for at, across in ipairs({ { 100, 50, 200, 50, 200, 150, 500, 150 }, { 100, 50, 200, 50, 200, 100, 200, 150, 500, 150 }, { 100, 50, 150, 50, 250, 150, 500, 150 } }) do
            local bypass = { 100, 50, 200, 50, 200, 150, 500, 150 }
            route = reach(order, { name = "Town Way", width = 8, pts = bypass }, { 100, 50, 140, 100, 260, 100, 500, 150 },
                { expectedPoints = bypass, replacementPoints = across }, { remove = "official:1:1" })
            assert(route and math.abs(route.len - (at == 3 and 441.4 or 500)) < 1, "a road crossing the removed one stays, case " .. at .. ", order " .. i)
        end
        -- 被刪的是一整個直角彎，地圖的新路從彎角斜穿過去（擦過彎角、在彎角內側 5 格）：兩段各是 45 度橫越，照畫
        for _, y in ipairs({ 100.5, 105 }) do
            local corner = { 40, 60, 160, 90, 197.5, y, 202.5, y, 500, 10 }
            route = reach(order, { name = "Town Way", width = 8, pts = corner }, { 40, 60, 140, 160, 200, 100, 260, 160, 500, 10 }, nil,
                { remove = { "official:1:1", "official:1:2" }, removeCount = 2, fromX = 40, fromY = 60, toX = 500, toY = 10 })
            assert(route and route.len < 482, "a road cutting a removed corner stays whole, y " .. y .. ", order " .. i)
        end
        -- 從被刪的路段慢慢岔出去：平行跟著走的那一截不畫，離開之後照畫
        local fork = { 100, 100, 290, 100, 500, 100 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = fork }, fork, { expectedPoints = fork, replacementPoints = { 100, 100, 290, 125, 500, 100 } },
            { remove = "official:1:0", toX = 100 })
        assert(roadsAt(graph, 138, 105) == "" and roadsAt(graph, 252, 120) == "Town Way", "only the part along the removed road is hidden, order " .. i)
        -- 很短又有小彎的路障：每一小段都斜，整體還是同一條路，封的和畫的哪一邊有彎都一樣
        local ledge2, kink = { 100, 299, 500, 299 }, { 100, 100, 151, 100, 157, 100, 500, 100 }
        for _, tip in ipairs({ 302.5, 306, 330 }) do
            _, graph = reach(order, { name = "Town Way", width = 8, pts = ledge2 }, ledge2,
                { expectedPoints = ledge2, replacementPoints = { 100, 299, 380, 300, 383.5, tip, 387, 300, 500, 299 }, navCut = { 1, 2 } }, { lots = { [town] = lotSet("1:1-1 2:2-2") }, toX = 100, toY = 299 })
            assert(roadsAt(graph, 383, 299) == "" and roadsAt(graph, 385, 299) == "" and roadsAt(graph, 370, 299) ~= "" and roadsAt(graph, 395, 299) ~= "",
                "a short bent barrier stays closed, tip " .. tip .. ", order " .. i)
        end
        -- 封段後面緊接急轉彎：最近的那段中途換成沒封的，也不能整截放行；多一個共線的點結果要一樣
        for _, line in ipairs({ { 100, 299, 500, 299 }, { 100, 299, 495, 299, 500, 299 } }) do
            _, graph = reach(order, { name = "Town Way", width = 8, pts = line }, line,
                { expectedPoints = line, replacementPoints = { 100, 299, 493, 302, 497, 303, 500, 299 }, navCut = { 1 } }, { lots = { [town] = lotSet("1:1-1 2:2-2") }, toX = 100, toY = 299 })
            assert(roadsAt(graph, 494.2, 299) == "" and not linked(graph, 100, 299, 500, 299), "a sharp turn right after a barrier does not reopen it, " .. #line / 2 .. " points, order " .. i)
        end
        -- 路很寬、封段只有 5 格，後面是一般的轉彎：看的範圍比封段長，也要封住
        _, graph = reach(order, { name = "Town Way", width = 15, pts = ledge2 }, ledge2,
            { expectedPoints = ledge2, replacementPoints = { 100, 299, 380, 302, 385, 302, 389, 310, 500, 299 }, navCut = { 1 } }, { lots = { [town] = lotSet("1:1-1 2:2-2") }, width = 15, toX = 100, toY = 299 })
        assert(roadsAt(graph, 382.5, 299) == "" and not linked(graph, 100, 299, 500, 299), "a short barrier on a wide road stays closed, order " .. i)
        _, graph = reach(order, { name = "Town Way", width = 8, pts = ledge2 }, ledge2, -- 兩頭都是 90 度轉彎
            { expectedPoints = ledge2, replacementPoints = { 100, 299, 380, 340, 380, 300, 385, 300, 385, 340, 500, 299 }, navCut = { 2 } }, { lots = { [town] = lotSet("1:1-1 2:2-2") }, toX = 100, toY = 299 })
        assert(roadsAt(graph, 382.5, 299) == "" and not linked(graph, 100, 299, 500, 299), "a short barrier between two corners stays closed, order " .. i)
        -- 封段起點附近就轉走（圓角、轉角差 1 格、慢慢繞開）：另一條開放的路，照畫；封掉的那段仍然不通
        local seven = { 100, 100, 140, 100, 170, 100, 200, 100, 350, 100, 420, 100, 500, 100 }
        for at, way in ipairs({ { 100, 100, 200, 100, 202, 100.536, 203.464, 102, 204, 104, 204, 250, 500, 100 }, { 100, 100, 140, 100, 170, 100, 201, 100, 201, 250, 420, 100, 500, 100 },
            { 100, 100, 200, 100, 222, 120, 328, 120, 350, 100, 420, 100, 500, 100 } }) do
            route, graph = reach(order, { name = "Town Way", width = 8, pts = way }, seven, nil, { remove = "official:1:3" })
            assert(route and route.len > 404 and roadsAt(graph, 275, 100) == "", "an open road leaving at the closure's start stays whole, way " .. at .. ", order " .. i)
        end
        -- 兩截封路中間隔著一段沒封的：沒封的那段照畫
        local gap = { 100, 100, 140, 100, 160, 100, 200, 100, 500, 100 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = gap }, gap, { expectedPoints = gap, replacementPoints = { 100, 100, 141, 100, 161, 101, 201, 100, 500, 110 } },
            { remove = { "official:1:0", "official:1:2" }, removeCount = 2, toX = 100 })
        assert(roadsAt(graph, 120, 100) == "" and roadsAt(graph, 151, 100.5) == "Town Way" and roadsAt(graph, 181, 100.5) == "", "the open stretch between two closures stays, order " .. i)
        -- 封段走過四分之三以上才轉走：算走完，不畫
        local turn = { 100, 100, 116, 100, 116, 60, 500, 60 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = turn }, { 100, 100, 115, 100, 115, 60, 500, 60 },
            { expectedPoints = turn, replacementPoints = { 100, 100, 113, 100, 113, 140, 500, 60 } }, { remove = "official:1:0", fromX = 500, fromY = 60, toX = 300, toY = 60 })
        assert(roadsAt(graph, 105, 100) == "" and not linked(graph, 100, 100, 500, 60), "turning off right after the barrier does not reopen it, order " .. i)
        -- 封段是路的盡頭、另一版往外多延伸一截：多的那截照畫
        local tip = { 100, 100, 200, 100, 500, 100 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = tip }, tip, { expectedPoints = tip, replacementPoints = { 60, 100, 200, 100, 500, 100 } }, { remove = "official:1:0", toX = 60 })
        assert(roadsAt(graph, 96.5, 100) == "Town Way" and roadsAt(graph, 150, 100) == "", "a longer version keeps the part beyond the closed end, order " .. i)
        -- 沿著封段到底才轉 90 度：轉走的那一截是開放的路，路口的支路接得上；兩個方向一樣
        local forth, back = { 100, 100, 200, 100, 350, 100, 500, 100 }, { 500, 100, 350, 100, 200, 100, 100, 100 }
        for at, way in ipairs({ { 100, 100, 200, 100, 200, 250, 500, 100 }, { 500, 100, 200, 250, 200, 100, 100, 100 } }) do
            route = reach(order, { name = "Town Way", width = 8, pts = way }, at == 1 and forth or back, nil, { remove = at == 1 and "official:1:0" or "official:1:2",
                side = { name = "Side Road", width = 6, pts = { 200, 20, 200, 100 } }, fromX = 200, fromY = 20, toX = 500, toY = 100 })
            assert(route and math.abs(route.len - 565.4) < 0.1, "the open road after a closure stays joined, way " .. at .. ", order " .. i)
        end
        -- 封段跨兩張圖的地：只有封的人自己那一半不畫
        local span = { 100, 100, 700, 100 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = span }, span, { expectedPoints = span, replacementPoints = { 100, 80, 700, 100 } },
            { lots = { [town] = lotSet("0:0-0 1:0-1 2:1-1") }, remove = "official:1:0", toX = 100 })
        assert(roadsAt(graph, 550, 95) == "Town Way" and roadsAt(graph, 640, 98) == "", "a removed road counts on its owner's ground only, order " .. i)
        _, graph = reach(order, { name = "Town Way", width = 8, pts = kink }, { 100, 100, 150, 100, 157, 100, 500, 100 },
            { expectedPoints = kink, replacementPoints = { 100, 100, 150, 100, 153.5, 102.5, 157, 100, 500, 100 } }, { remove = "official:1:1", toX = 100 })
        assert(not linked(graph, 100, 100, 500, 100) and roadsAt(graph, 140, 100) ~= "" and roadsAt(graph, 170, 100) ~= "", "a bent copy does not reopen a short barrier, order " .. i)
        -- 繞開 19 格是另一條路：吸附容差只看這兩條的寬度，遠方多一條寬路不影響
        for _, far in ipairs({ 4, 17 }) do
            route = reach(order, { name = "Town Way", width = 4, pts = { 100, 100, 150, 119, 250, 119, 500, 100 } }, { 100, 100, 150, 100, 250, 100, 500, 100 }, nil,
                { remove = "official:1:1", side = { name = "Far Road", width = far, pts = { 2000, 2000, 2100, 2000 } } })
            assert(route and math.abs(route.len - 404.2) < 1, "a wide road far away changes nothing, width " .. far .. ", order " .. i)
        end
        -- 路貼著格線走，兩個版本差一格落在線的兩側：地圖在它那側封了，原版也不能在另一側畫
        local ledge = { 100, 200, 100, 299, 500, 299, 500, 200 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 200, 100, 302, 500, 299, 500, 200 } }, ledge, { expectedPoints = { 100, 200, 100, 302, 500, 299, 500, 200 },
            replacementPoints = { 100, 200, 100, 302, 150, 301, 250, 301, 400, 301, 500, 301, 500, 200 }, navCut = { 2 } }, { lots = { [town] = lotSet("0:1-1 1:2-2 1:1-1 2:2-2") }, toX = 100, toY = 290 })
        assert(roadsAt(graph, 200, 299) == "" and not linked(graph, 100, 200, 500, 200), "a closure on one side of the border line closes both sides, order " .. i)
        -- 只算地主自己封的，而且只封那一趟：地圖在原版的地上封路不算數；髮夾彎隔壁那趟沒封就照畫
        local bends = { 40, 100, 250, 100, 250, 106, 60, 106, 60, 160, 500, 160 }
        for _, by in ipairs({ "map", "vanilla" }) do
            _, graph = reach(order, { name = "Town Way", width = 8, pts = bends }, bends, { expectedPoints = bends, navCut = by == "map" and { 0 } or nil,
                replacementPoints = { 40, 100, 250, 100, 250, 107, 60, 107, 60, 160, 300, 161, 500, 160 } }, { remove = by == "vanilla" and "official:1:0" or nil, toX = 60, toY = 160 })
            assert(roadsAt(graph, 150, 100) == (by == "map" and "Straight" or ""), "only the owner of the ground closes a road, " .. by .. ", order " .. i)
            assert(roadsAt(graph, 150, 107) == "Town Way", "the open lane beside a closed one stays, " .. by .. ", order " .. i)
        end
        -- 封路中間有彎：原版直走過地圖封掉的彎要斷開；地圖直走過原版刪掉的彎是作者改的路，照畫
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 299, 500, 299 } }, { 100, 299, 500, 299 }, { expectedPoints = { 100, 299, 500, 299 },
            replacementPoints = { 100, 299, 360, 300, 380, 300, 380, 340, 500, 299 }, navCut = { 1, 2 } }, { lots = { [town] = lotSet("1:1-2 2:1-2") }, toX = 300 })
        assert(not linked(graph, 100, 299, 500, 299) and roadsAt(graph, 370, 299) == "", "a barrier with a corner stays closed, order " .. i)
        local bend = { 100, 100, 200, 100, 220, 100, 220, 140, 500, 100 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = bend }, bend, { expectedPoints = bend, replacementPoints = { 100, 100, 150, 100, 250, 100, 350, 100, 500, 100 } },
            { remove = { "official:1:1", "official:1:2" }, removeCount = 2, lots = { [town] = lotSet("1:0-1 2:0-1") } })
        assert(roadsAt(graph, 210, 100) == "Town Way", "a map's way past a bend vanilla removed stays, order " .. i)
        -- 地圖封了跨過格界的那段：原版那頭是一般的路尾，旁邊的路照樣接得上
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 500, 100 } }, { 100, 100, 500, 100 },
            { expectedPoints = { 100, 100, 500, 100 }, replacementPoints = { 100, 100, 280, 100, 320, 100, 500, 100 }, navCut = { 1 } },
            { side = { name = "Side Road", width = 8, pts = { 303, 40, 303, 160 } }, toX = 250 })
        assert(linked(graph, 100, 100, 303, 40) and not linked(graph, 100, 100, 500, 100), "a closed crossing leaves an ordinary road end, order " .. i)
        -- 地圖那條只擦過自己的地半格：兩頭是同一點，不能硬拼
        local graze = { 60, 290, 60, 70, 291, 292, 365, 350 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = graze }, graze, { expectedPoints = graze, replacementPoints = { 60, 290, 60, 70, 291, 292, 324, 321, 365, 350 } })
        assert(linked(graph, 60, 290, 365, 350), "half a cell of the map's ground keeps the road whole, order " .. i)
        -- 地圖把路往原版那頭拉長 40 格去接別的路：照舊接得到
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 500, 100 } }, { 100, 100, 500, 100 },
            { expectedPoints = { 100, 100, 500, 100 }, replacementPoints = { 100, 60, 100, 100, 500, 100 } })
        assert(linked(graph, 100, 60, 500, 100), "a start the map made longer is kept, order " .. i)
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 500, 100, 100, 100 } }, { 500, 100, 100, 100 },
            { expectedPoints = { 500, 100, 100, 100 }, replacementPoints = { 500, 100, 100, 100, 100, 60 } })
        assert(linked(graph, 100, 60, 500, 100), "an end the map made longer is kept, order " .. i)
        -- 地圖的修正有一點剛好在格界上，原版前 2 格有個彎：同一條路不吸附自己，交接點不能被拉過去
        local bend = { 100, 100, 298, 100, 300, 101, 304, 98, 500, 160 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 298, 100, 302, 102, 500, 160 } }, { 100, 100, 298, 100, 302, 102, 500, 160 },
            { expectedPoints = { 100, 100, 298, 100, 302, 102, 500, 160 }, replacementPoints = bend })
        assert(roadsAt(graph, 302, 99.5) == "Town Way" and linked(graph, 100, 100, 500, 160), "one road does not attach to itself at the border, order " .. i)
        -- 地圖在自己的地上挪了兩頭：仍是同一條路，原版的地上只有原版那條
        for _, pts in ipairs({ { 100, 100, 500, 100 }, { 500, 100, 100, 100 } }) do
            local moved = pts[1] == 500 and { 500, 140, 450, 100, 100, 100 } or { 100, 100, 450, 100, 500, 140 }
            _, graph = reach(order, { name = "Town Way", width = 8, pts = pts }, pts, { expectedPoints = pts, replacementPoints = moved })
            assert(roadsAt(graph, 200, 100) == "Straight" and linked(graph, 100, 100, 500, 140), "an end moved on the map's own ground, from " .. pts[1] .. ", order " .. i)
        end
        -- 地圖在原版的地上走法不同：兩種走法都留，同名只列一筆
        local _, _, detourCore = reach(order, { name = "Straight", width = 8, pts = { 100, 100, 150, 160, 250, 100, 500, 100 } }, { 100, 100, 150, 100, 250, 100, 500, 100 })
        assert(rowsNamed(detourCore, "Straight") == 1, "one row for a road with two shapes, order " .. i)
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 150, 160, 250, 100, 500, 100 } }, { 100, 100, 150, 100, 250, 100, 500, 100 })
        assert(roadsAt(graph, 125, 130) == "Town Way" and roadsAt(graph, 125, 100) == "Straight", "both shapes are drawn on vanilla ground, order " .. i)
        -- 格界偏了 3 格：原版那段照留，地圖那條也照舊整條通
        _, graph = reach(order, { name = "Town Way", width = 8, pts = { 100, 100, 350, 100, 500, 100 } }, { 100, 100, 350, 100, 500, 100 },
            { expectedPoints = { 100, 100, 350, 100, 500, 100 }, replacementPoints = { 100, 100, 300, 103, 350, 100, 500, 100 } })
        assert(roadsAt(graph, 200, 100) ~= "" and linked(graph, 100, 100, 500, 100), "three cells apart at the border keeps both, order " .. i)
        -- 形狀不同的兩條，靠得夠近就接：只接得到原版那段的小路往前走，不必退回起點繞；遠處有封路也一樣
        for _, far in ipairs({ false, { 2 } }) do
            local mapPts = { 100, 100, 350, 108, 500, 100 }
            route = reach(order, { name = "Town Way", width = 8, pts = mapPts }, { 100, 100, 350, 100, 500, 100 }, far and { expectedPoints = mapPts,
                replacementPoints = { 100, 100, 350, 108, 480, 101, 490, 101, 500, 100 }, navCut = far } or nil,
                { side = { name = "Side Road", width = 2, pts = { 250, 40, 250, 91 } }, fromX = 250, fromY = 40, toX = 450, toY = 102.6 })
            assert(route and route.len < 280, "two close roads of different shape join at the border, order " .. i .. ", len=" .. tostring(route and route.len))
        end
        -- 修正讓路多進自己的地一次、離真正的交接點只有 10 格：不能多拉一條斜線過去，封掉的那段也不畫
        local loop = { 100, 308, 580, 308, 580, 580, 301, 580, 301, 320, 320, 510 }
        _, graph = reach(order, { name = "Town Way", width = 8, pts = loop }, loop, { expectedPoints = loop, navCut = { 3 },
            replacementPoints = { 100, 308, 306, 298, 306, 302, 580, 302, 580, 309, 580, 580, 298, 580, 298, 308, 300, 308, 320, 510 } },
            { lots = corner.lots, toX = 250, toY = 308 })
        assert(roadsAt(graph, 303, 304) == "" and roadsAt(graph, 580, 305) == "", "no line is invented beside the crossing, order " .. i)
        -- 形狀不同、封路在 260 格外：兩條真的交叉的地方照樣是路口
        local ring = { 100, 100, 370, 65, 370, 210, 150, 250, 130, 250, 100, 250 }
        route = reach(order, { name = "Town Way", width = 8, pts = ring }, { 100, 100, 550, 100, 550, 250, 150, 250, 130, 250, 100, 250 },
            { expectedPoints = ring, navCut = { 3 } }, { lots = { [town] = lotSet("0:0-0 1:1-1") }, fromX = 550, fromY = 175, toX = 100, toY = 100 })
        assert(route and math.abs(route.len - 562.26) < 1, "a far closure keeps the real crossing, order " .. i .. ", len=" .. tostring(route and route.len))
        -- 地圖封了格界旁的 3 格：遠處有沒有差一點（還算不算同一條路）都不能讓原版那條把缺口接回來
        for _, farY in ipairs({ 100, 101 }) do
            local mapPts = { 100, 100, 300, 100, 303, 100, 410, farY, 500, 100 }
            _, graph = reach(order, { name = "Town Way", width = 8, pts = mapPts }, { 100, 100, 300, 100, 303, 100, 410, 100, 500, 100 },
                { expectedPoints = mapPts, navCut = { 1 } }, { toX = 250 })
            assert(not linked(graph, 100, 100, 500, 100) and roadsAt(graph, 299, 100) ~= "" and roadsAt(graph, 301.5, 100) == "" and roadsAt(graph, 304, 100) == "Town Way",
                "a closed gap stays closed, far vertex y=" .. farY .. ", order " .. i)
        end
    end
    -- 一條原版路的副本散在好幾組：每條原版路只結算一次，和來源的先後無關
    local anchor = { name = "Anchor", width = 8, pts = { 2000, 2000, 2100, 2000 } }
    local function many(label, rows, entries, lots, orders, opts, test)
        rows[#rows + 1] = anchor
        local own = { schemaVersion = 1, tag = "many", targetSrc = canonical, geometryCount = #rows, geometrySet = {}, legacyCount = opts.legacy and 1 or nil, legacy = opts.legacy,
            removeCount = 0, remove = {}, widthCount = 0, width = {}, surfaceCount = 0, surface = {}, addCount = 0, add = {}, bridgeCount = 0, bridge = {} }
        for i, row in ipairs(rows) do own.geometrySet[nav.fingerprintKey(row)] = "official:" .. i end
        entries.van = { dir = canonical, rows = rows }
        for _, order in ipairs(orders) do
            local sources, dirs = {}, {}
            for key in order:gmatch("%S+") do sources[#sources + 1], dirs[#dirs + 1] = entries[key], entries[key].dir end
            local _, state, graph = world(sources, dirs, phys(lots), { patch = own, repairs = opts.repairs, px = 2010, py = 2000, qx = 2090, qy = 2000 })
            assert(state == "applied", label .. ", " .. order .. ": road patch " .. state)
            test(graph, label .. ", " .. order)
        end
    end
    local pRoad, qRoad = { 0, 150, 0, 300, 0, 500 }, { 700, 150, 700, 300, 700, 500 }
    many("a repair that lands on another road's ends", { { name = "P", width = 8, pts = pRoad }, { name = "Q", width = 8, pts = qRoad } }, {
        car = { dir = carrier, rows = { { name = "Local P", width = 8, pts = pRoad }, { name = "Local Q", width = 8, pts = qRoad }, anchor } },
        city = { dir = city, rows = { { name = "City P", width = 8, pts = pRoad } } }, town = { dir = town, rows = { { name = "Town P", width = 8, pts = pRoad } } },
    }, { [town] = lotSet("0:0-0 1:1-1"), [city] = lotSet("0:1-1 1:2-2") }, { "town city car van", "car city town van", "city town van", "car town city van" },
        { repairs = { [town] = { [0] = { expectedPoints = pRoad, replacementPoints = { 700, 150, 0, 200, 700, 500 }, navCut = { 0 } } } } }, function(graph, label)
            -- 兩張地圖之間照載入順序；翻譯載體排哪裡都一樣
            assert((roadsAt(graph, 0, 220) == "City P") == (label:find("city") < label:find("town", 1, true)), label .. ": the first map wins")
            assert(roadsAt(graph, 700, 220) ~= "" and roadsAt(graph, 700, 400) ~= "", label .. ": the other vanilla road stays")
        end)
    do -- 拿掉的部分切成新的段，逐段的寬度跟著原本那段
        -- 哪些部分會把封路接回來：封掉的那條、另一版、期望拿掉的部分（起段, 起 t, 訖段, 訖 t），吸附距離 12.5
        for name, case in pairs({
            ["crossing a short barrier"] = { { 100, 100, 110, 100 }, { 0, 0, 205, 210 }, {} },
            ["backwards"] = { { 100, 100, 110, 100 }, { 200, 102, 0, 102 }, { 1, 0.45, 1, 0.5 } },
            ["leaving in between"] = { { 100, 100, 200, 100 }, { 90, 100, 120, 120, 180, 120, 210, 100 }, {} },
            ["drifting away"] = { { 100, 100, 300, 100 }, { 100, 100, 200, 140, 300, 250 }, {} },
            ["owned half only"] = { { 100, 100, 500, 100 }, { 100, 100, 500, 100 }, { 1, 0, 1, 0.5 } },
            ["owned end, then turning off"] = { { 280, 100, 500, 100 }, { 200, 100, 304, 100, 304, 0 }, { 1, 80 / 104, 1, 100 / 104 } },
            ["turning off before the end"] = { { 100, 100, 200, 100 }, { 100, 100, 180, 100, 186, 94, 186, 0 }, { 1, 0, 1, 1 } },
            ["joining after the start"] = { { 100, 100, 200, 100 }, { 114, 0, 114, 94, 120, 100, 200, 100 }, { 3, 0, 3, 1 } },
            ["short parallels around a crossing"] = { { 140, 100, 260, 100 }, { 100, 200, 190, 110, 200, 110, 200, 90, 210, 90, 290, 10 }, {} },
            ["a slanted barrier"] = { { 100, 100, 150, 100, 154, 102, 158, 105, 170, 100, 250, 100 }, { 100, 100, 250, 100 }, { 1, 1 / 3, 1, 58 / 150 }, { [2] = true, [3] = true } },
            ["a barrier across the road"] = { { 100, 100, 150, 100, 150, 106, 156, 106, 156, 100, 250, 100 }, { 100, 100, 250, 100 }, { 1, 49 / 150, 1, 51 / 150 }, { [2] = true } },
            ["a barrier with a corner"] = { { 100, 100, 150, 100, 170, 100, 170, 140, 290, 100 }, { 100, 100, 290, 100 }, { 1, 50 / 190, 1, 70 / 190 }, { [2] = true, [3] = true } },
            ["a barrier with a short straight part"] = { { 100, 100, 150, 100, 156, 100, 156, 140, 290, 100 }, { 100, 100, 290, 100 }, { 1, 50 / 190, 1, 56 / 190 }, { [2] = true, [3] = true } },
            ["a kink in a barrier"] = { { 100, 100, 146, 100, 148, 98, 148, 200 }, { 98, 148, 196, 50 }, {}, { true, true, true } },
            ["a barrier with two corners"] = { { 100, 100, 150, 100, 150, 140, 158, 140, 158, 200 }, { 50, 140, 299, 140 }, {}, { true, true, true, true } },
            ["crossing one part of a barrier"] = { { 100, 100, 114, 100, 114, 200 }, { 20, 50, 193, 150 }, {}, { true, true } },
            ["crossing a wide closed bend"] = { { 100, 100, 111.5, 102.3, 121.2, 108.8, 127.7, 118.5, 130, 130 }, { 50, 109, 200, 109 }, {}, { true, true, true, true } },
            ["a closed ring"] = { { 100, 100, 200, 100, 200, 200, 100, 200, 100, 100 }, { 50, 150, 150, 50 }, {}, { true, true, true, true } },
            ["a barrier that only touches owned ground"] = { { 150, 100, 0, 100, -100, 100 }, { 150, 100, -100, 100 }, {}, { [2] = true } },
            ["a barrier between two gentle bends"] = { { 100, 100, 150, 100, 164, 107, 169, 107, 183, 100, 250, 100 }, { 100, 100, 250, 100 }, { 1, 64 / 150, 1, 69 / 150 }, { [3] = true } },
            ["a barrier after a gentle bend"] = { { 100, 100, 150, 100, 164, 107, 169, 107, 169, 180 }, { 100, 100, 250, 100 }, { 1, 64 / 150, 1, 69 / 150 }, { [3] = true } },
            ["a slow way around"] = { { 140, 100, 260, 100 }, { 100, 110, 140, 111, 200, 120, 260, 111, 299, 110 }, {} },
            ["a map road straight past a bend vanilla removed"] = { { 100, 100, 150, 100, 170, 100, 170, 140, 290, 100 }, { 100, 100, 290, 100 }, {}, { [2] = true, [3] = true }, true },
            ["a barrier with a rounded corner"] = { { 20, 100, 80, 100, 100, 100, 105, 102.1, 108.8, 105.9, 110.9, 110.9, 110.9, 150, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.425 }, { [2] = true, [3] = true, [4] = true, [5] = true, [6] = true } },
            ["a barrier in a slow bend"] = { { 20, 100, 80, 101, 100, 101, 118.1, 109.5, 131, 124.8, 136.2, 144.1, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.49 }, { [2] = true, [3] = true, [4] = true, [5] = true } },
            ["a slightly slanted part of a barrier"] = { { 20, 100, 80, 101, 115, 112.4, 115, 156, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.475 }, { [2] = true, [3] = true } },
            ["a short way out before a closed end"] = { { 250, 100, 95, 100, 85, 100 }, { 250, 100, 95, 100, 95, 112 }, {}, { [2] = true } },
            ["a short street across"] = { { 100, 100, 110, 100 }, { 105, 88, 105, 112 }, {} },
            ["a barrier with a corner, backwards"] = { { 100, 100, 150, 100, 170, 100, 170, 140, 290, 100 }, { 290, 100, 100, 100 }, { 1, 120 / 190, 1, 140 / 190 }, { [2] = true, [3] = true } },
            ["a barrier inside a jog"] = { { 0, 107, 135.6, 100, 150, 90, 157.6, 91.2, 157.6, 100, 280, 92 }, { 0, 107, 280, 92 }, { 1, 0.537, 1, 0.566 }, { [3] = true } },
            ["a barrier owned in two pieces"] = { { 285, 0, 285, 100, 650, 100 }, { 185, 70.2, 385, 123.8 }, { 1, 0.5, 1, 0.575 }, { true, true } },
            ["a tiny first step of a barrier"] = { { 20, 100, 100, 100, 103, 100, 140, 130 }, { 20, 100, 103, 100, 103, 0 }, {}, { [2] = true, [3] = true } },
            ["leaving halfway, at a cell line"] = { { 100, 200, 100, 280, 100, 320, 150, 320 }, { 100, 200, 100, 302, 0, 302 }, {}, { [2] = true, [3] = true } },
            ["a short way in after a closed end"] = { { 85, 100, 95, 100, 250, 100 }, { 95, 112, 95, 100, 250, 100 }, {} },
            ["the open lane beside a longer closed one"] = { { 100, 108, 200, 108, 200, 102, 115, 102 }, { 50, 100, 250, 100 }, {} },
            ["a barrier with a corner and points in between"] = { { 20, 100, 80, 100, 83.5, 100, 87, 100, 90.5, 100, 94, 100, 97.5, 100, 100, 100, 100, 140, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.4 },
                { [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true, [8] = true } },
            ["two owned cells of a barrier"] = { { 500, 100, 310, 100, 298, 100, 298, 20 }, { 500, 100, 298, 100, 298, 250 }, {}, { [2] = true, [3] = true } },
            ["a long barrier, two owned cells of it"] = { { 500, 100, 400, 100, 200, 100, 200, 20 }, { 500, 100, 298, 100, 298, 250 }, {}, { [2] = true } },
            ["across a short closed corner"] = { { 0, 200, 88, 112, 100, 100, 112, 112, 200, 200 }, { 0, 104, 200, 104 }, {}, { [2] = true, [3] = true } },
            ["a long part, then a slight bend"] = { { 20, 100, 80, 100, 128, 111.5, 132.6, 113.4, 132.6, 150, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.54 }, { [2] = true, [3] = true, [4] = true } },
            ["a slight bend, then a long part"] = { { 220, 100, 131.3, 150, 131.3, 112.8, 128, 111.5, 80, 100, 20, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.54 }, { [2] = true, [3] = true, [4] = true } },
            ["a part made of small steps"] = { { 20, 100, 100, 100, 103, 100, 106, 100.4, 106, 140, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.4, 1, 0.43 }, { [2] = true, [3] = true, [4] = true } },
            ["a copy of a bent road closed from end to end"] = { { 100, 100, 111.5, 106, 103.6, 122 }, { 102, 97, 112, 109, 102, 120 }, { 1, 0.0625, 1, 1, 2, 0, 2, 1 }, { [1] = true, [2] = true }, true },
            ["a wobbly copy of a closed road"] = { { 100, 100, 120, 100 }, { 100, 100, 104, 107, 110, 98, 116, 107, 120, 100 }, { 1, 0, 1, 1, 2, 0, 2, 1, 3, 0, 3, 1, 4, 0, 4, 1 } },
            ["beside a jog that is closed"] = { { 279, 361, 233.7, 376.4, 227.7, 374.2, 224.3, 379.6, 179, 395 }, { 279, 361, 226, 383, 190, 415 }, { 1, 0.827, 1, 1 }, { [2] = true, [3] = true }, true },
            ["beside a jog that is closed, from the other end"] = { { 279, 361, 233.7, 376.4, 227.7, 374.2, 224.3, 379.6, 179, 395 }, { 190, 415, 226, 383, 279, 361 }, { 2, 0, 2, 0.173 }, { [2] = true, [3] = true }, true },
            ["a closure that only faces the next map's ground"] = { { 100, 90, 295, 100, 400, 100, 500, 20 }, { 120, -10.9, 210.8, 39.5, 310.8, 95.06, 500, 20 }, {}, { [2] = true } },
            ["a closure across the border, half of it beside this road"] = { { 100, 90, 295, 100, 400, 100, 500, 20 }, { 108, -10.9, 198.8, 39.5, 318.8, 106.2, 500, 20 }, { 2, 0.826, 2, 0.841 }, { [2] = true } },
            ["a barrier across the road, leaning back"] = { { 100, 100, 150, 100, 149.8, 108, 152, 108, 152, 100, 250, 100 }, { 100, 98, 250, 98 }, { 1, 0.327, 1, 0.34 }, { [2] = true } },
            ["past the corner of a closed ring"] = { { 100, 100, 200, 100, 200, 200, 100, 200, 100, 100 }, { 50, 123, 100, 100, 290, 32 }, {}, { true, true, true, true } },
            ["a barrier with a repeated point"] = { { 20, 100, 80, 100, 80, 100, 100, 100, 100, 140, 220, 100 }, { 20, 100, 220, 100 }, { 1, 0.3, 1, 0.4 }, { [2] = true, [3] = true, [4] = true } },
            ["between the ends of a nearly closed ring"] = { { 100, 104, 100, 200, 200, 200, 200, 100, 100, 100 }, { 90, 0, 95, 80, 95, 125, 0, 140 }, {}, { true, true, true, true }, true },
            ["a rough copy of a road closed to its last point"] = { { 100, 100, 92, 117.2, 102, 117.7 }, { 100, 102, 96.7, 111.2, 93, 132.2, 100.9, 127.3, 85, 130.7 }, { 1, 0, 1, 1, 2, 0, 2, 0.273 }, { true, true }, true },
            ["a copy of a closed road across a cell border"] = { { 103, 290, 108, 304 }, { 103, 290, 108, 304 }, { 1, 0, 1, 1 }, { true }, true },
            ["a barrier far along the road"] = { { 100, 300, 100, 100, 160, 100, 180, 100, 260, 100 }, { 110, 100, 260, 100 }, { 1, 1 / 3, 1, 7 / 15 }, { [3] = true }, true },
            ["a barrier leaning over the border"] = { { 303, 100, 303, 180, 294, 186, 303, 202, 303, 300 }, { 303, 100, 303, 300 }, { 1, 0.41, 1, 0.43 }, { [2] = true } },
            ["the open lane beside a closed one"] = { { 100, 108, 200, 108, 200, 102, 100, 102 }, { 50, 100, 250, 100 }, {} },
            ["a short overlap"] = { { 100, 100, 299, 100 }, { 0, 100, 115, 100, 115, 0 }, {} },
            ["two short overlaps"] = { { 100, 100, 299, 100 }, { 0, 100, 115, 100, 115, 130, 180, 130, 180, 100, 200, 100, 200, 0 }, {} },
            ["closed from the second part on"] = { { 50, 100, 100, 100, 200, 100 }, { 50, 100, 200, 100 }, { 1, 1 / 3, 1, 1 }, { [2] = true } },
        }) do
            local parts = nav.shutParts({ pts = case[2], width = 8, src = "B" }, { { pts = case[1], width = 8, src = "A", segRemoved = case[4] or { true } } }, function(cx) return (cx == 0 or cx == 2) and "A" or "B" end, not case[5])
            assert(#parts == #case[3], name .. ": " .. table.concat(parts, " "))
            for q = 1, #parts do assert(math.abs(parts[q] - case[3][q]) < 0.006, name .. ": " .. table.concat(parts, " ")) end
        end
        local cut = nav.hideParts({ pts = { 0, 0, 10, 0, 20, 0 }, segWidth = { [2] = 6 }, segRemoved = {} }, { 1, 0.5, 2, 0.5 })
        assert(table.concat(cut.pts, ",") == "0,0,5.0,0.0,10,0,15.0,0.0,20,0", table.concat(cut.pts, ","))
        assert(not cut.segRemoved[1] and cut.segRemoved[2] and cut.segRemoved[3] and not cut.segRemoved[4] and cut.segWidth[2] == nil and cut.segWidth[4] == 6, "pieces keep their own segment's width")
    end
    -- 先到的那份對不上、後到的在自己的地上封了路：後到的不能當重複丟掉，封路照算
    many("a closure of a later map", { { name = "P", width = 8, pts = pRoad } }, {
        car = { dir = carrier, rows = { { name = "Local P", width = 8, pts = pRoad }, anchor } },
        city = { dir = city, rows = { { name = "City P", width = 8, pts = pRoad } } }, town = { dir = town, rows = { { name = "Town P", width = 8, pts = pRoad } } },
    }, { [town] = lotSet("0:0-0 1:1-1"), [city] = lotSet("0:1-1 1:2-2") }, { "city town van", "town city van", "car city town van", "city town car van" },
        { repairs = { [town] = { [0] = { expectedPoints = pRoad, navCut = { 0 } } }, [city] = { [0] = { expectedPoints = pRoad, replacementPoints = { 0, 150, 3, 300, 0, 500 } } } } },
        function(graph, label)
            assert(roadsAt(graph, 0, 220) == "" and dist2To(graph, 1.4, 220) > 100 and dist2To(graph, 1, 420) < 4, label .. ": Town closed its own ground")
        end)
    local newWay, oldWay = { 0, 150, 0, 300, 0, 500, 60, 500, 60, 150 }, { 0, 150, 0, 300, 0, 480, 30, 490, 60, 480, 60, 150 }
    for _, closer in ipairs({ town, city }) do
        many("new and old copies of one road", { { name = "Way", width = 8, pts = newWay } }, {
            car = { dir = carrier, rows = { { name = "Local Way", width = 8, pts = oldWay }, anchor } },
            town = { dir = town, rows = { { name = "Town Way", width = 8, pts = newWay } } }, city = { dir = city, rows = { { name = "City Way", width = 8, pts = oldWay } } },
        }, { [town] = lotSet("0:0-0 1:1-1"), [city] = lotSet("0:1-1 1:2-2") }, { "town car city van", "town city van car", "city town car van", "car town city van" },
            { legacy = { [nav.fingerprintKey({ width = 8, pts = oldWay })] = { width = 8, pts = newWay } },
                repairs = { [closer] = { [0] = { expectedPoints = closer == town and newWay or oldWay, navCut = { closer == town and 0 or 1 } } } } }, function(graph, label)
                assert(roadsAt(graph, 0, closer == town and 220 or 400) == "", label .. ": " .. closer .. " closed its own ground")
                assert(roadsAt(graph, 0, closer == town and 400 or 220) ~= "" and roadsAt(graph, 60, 220) ~= "", label .. ": the rest stays")
            end)
    end
    -- 一張沒佔地的圖把原版路修成別張圖自己的路：兩條互不相干，誰都不能因此消失
    local own = { 100, 500, 250, 500 }
    for _, lots in ipairs({ lotSet("0:1-1 1:2-2"), lotSet("4:3-3 5:4-4") }) do
        many("an unrelated road behind a repair", { { name = "P", width = 8, pts = { 100, 100, 450, 100 } } }, {
            town = { dir = town, rows = { { name = "Town Own", width = 8, pts = own } } }, city = { dir = city, rows = { { name = "City P", width = 8, pts = { 100, 100, 450, 100 } } } },
            village = { dir = "Village", rows = { { name = "Village P", width = 8, pts = { 100, 100, 450, 100 } } } },
        }, { [town] = lots, Village = lotSet("1:0-0 2:1-1") }, { "town city village van", "city town village van", "town village city van", "village city town van" },
            { repairs = { [city] = { [0] = { expectedPoints = { 100, 100, 450, 100 }, replacementPoints = own } } } }, function(graph, label)
                assert(roadsAt(graph, 150, 500) == "Town Own", label .. ": the map's own road stays, got " .. roadsAt(graph, 150, 500))
                assert(roadsAt(graph, 400, 100) == "Village P" and linked(graph, 100, 100, 450, 100), label .. ": the vanilla road stays whole")
            end)
    end
    -- 別張圖先到、和原版無關的路封掉了：後到的修正撞上同樣的頭尾，照舊不收，不能把它接回來
    many("a closed road of another map", { { name = "P", width = 8, pts = { 100, 100, 450, 100 } } }, {
        town = { dir = town, rows = { { name = "Town Own", width = 8, pts = own } } }, city = { dir = city, rows = { { name = "City P", width = 8, pts = { 100, 100, 450, 100 } } } },
    }, { [town] = lotSet("0:1-1 1:2-2"), [city] = lotSet("1:0-0 2:1-1") }, { "town city van" },
        { repairs = { [town] = { [0] = { expectedPoints = own, navCut = { 0 } } }, [city] = { [0] = { expectedPoints = { 100, 100, 450, 100 }, replacementPoints = own } } } },
        function(graph, label) assert(roadsAt(graph, 150, 500) == "", label .. ": stays closed") end)
    crossBorder("repaired vertex on the border", straight.pts, { 120, 100, 300, 101, 480, 100 })
    crossBorder("repaired inside the map", straight.pts, { 120, 100, 310, 104, 480, 100 })
    -- 斜著擦過格角、只在隔壁格留下不到 1 毫米：交接點不能因此漏記
    local slant = { name = "Slant", width = 8, pts = { 100, 100.0005, 500, 500.0005 } }
    local slantPatch = { schemaVersion = 1, tag = "slant", targetSrc = canonical, geometryCount = 1, geometrySet = { [nav.fingerprintKey(slant)] = "official:1" },
        removeCount = 0, remove = {}, widthCount = 0, width = {}, surfaceCount = 0, surface = {}, addCount = 0, add = {}, bridgeCount = 0, bridge = {} }
    local slantRoute, slantState = world({ { dir = town, rows = { slant } }, { dir = canonical, rows = { slant } } }, { town, canonical },
        phys({ [town] = lotSet("1:1-1 2:2-2") }), { patch = slantPatch, px = 100, py = 100, qx = 500, qy = 500,
            repairs = { [town] = { [0] = { expectedPoints = slant.pts, replacementPoints = { 100, 100.0005, 300, 302, 500, 500.0005 } } } } })
    assert(slantState == "applied" and slantRoute and math.abs(slantRoute.len - 566) < 3, "a road grazing a cell corner still crosses")
    crossBorder("same road after rounding", { 120, 99.875, 480, 100.375 }, nil, { 120, 100, 480, 100.5 })

    -- 修正後才變成和原版一樣的那條：地圖封掉的路段照樣封住，原版不得在那格補回來
    local _, sealedState, sealed = world({ otherMap, vanilla }, { town, canonical }, phys({ [town] = lower, [canonical] = upper }),
        { px = 0, py = 280, repairs = { [town] = { [0] = { navCut = { 1 }, expectedPoints = other[1].pts, replacementPoints = official[3].pts } } } })
    assert(sealedState == "applied" and roadsAt(sealed, 30, 500) == "" and roadsAt(sealed, 0, 400) == "Other Way",
        "a section the map closed after reshaping the road stays closed")

    -- 折線的原始頂點剛好在格角：那不是切點，旁邊的路照樣接得上
    local bend = { name = "Bend", width = 8, pts = { 100, 320, 300, 300, 320, 100 } }
    local bendPatch = { schemaVersion = 1, tag = "bend", targetSrc = canonical, geometryCount = 1, geometrySet = { [nav.fingerprintKey(bend)] = "official:1" },
        removeCount = 0, remove = {}, widthCount = 0, width = {}, surfaceCount = 0, surface = {}, addCount = 0, add = {}, bridgeCount = 0, bridge = {} }
    local bendRoute, bendState = world({ { dir = town, rows = { { name = "Town Way", width = 8, pts = bend.pts } } },
        { dir = "Side", rows = { { name = "Side Road", width = 8, pts = { 120, 486, 486, 120 } } } }, { dir = canonical, rows = { bend } } },
        { town, "Side", canonical }, phys(owned), { patch = bendPatch, px = 100, py = 320, qx = 486, qy = 120 })
    assert(bendState == "applied" and bendRoute and bendRoute.snapDist < 0.01, "a side road still joins at a bend on a cell corner")

    -- 地圖抄的是上一版的原版路：和有沒有載體、載體排哪裡無關；沒佔地就只剩現行那條
    local oldCopy = { dir = town, rows = { { name = "Town Way", width = 8, pts = { 0, 150, 0, 480, 10, 500, 60, 500, 60, 150 } } } }
    local oldPatch = {}
    for k, v in pairs(patch) do oldPatch[k] = v end
    local oldCarrier = copyRows(official, "Translated "); oldCarrier[3].pts = oldCopy.rows[1].pts
    local newWay = { name = "Long Way", width = 8, pts = { 0, 150, 0, 500, 30, 500, 60, 500, 60, 150 } }
    local newRows = { official[1], official[2], newWay }
    oldPatch.geometrySet = {}
    for i, row in ipairs(newRows) do oldPatch.geometrySet[nav.fingerprintKey(row)] = "official:" .. i end
    oldPatch.legacy = { [nav.fingerprintKey(oldCopy.rows[1])] = { width = 8, pts = newWay.pts } }
    oldPatch.legacyCount = 1
    for label, order in pairs({ ["old copy, vanilla"] = { oldCopy, { dir = canonical, rows = newRows } },
        ["old copy, old carrier, vanilla"] = { oldCopy, { dir = carrier, rows = oldCarrier }, { dir = canonical, rows = newRows } },
        ["old carrier, old copy, vanilla"] = { { dir = carrier, rows = oldCarrier }, oldCopy, { dir = canonical, rows = newRows } } }) do
        local dirs = {}
        for i, entry in ipairs(order) do dirs[i] = entry.dir end
        for _, owner in ipairs({ true, false }) do
            local _, state, graph = world(order, dirs, phys(owner and owned or nil), { patch = oldPatch, px = 0, py = 280 })
            assert(state == "applied", label .. ": road patch " .. state)
            assert((roadsAt(graph, 5, 490) == "Town Way") == owner and (roadsAt(graph, 5, 500) == "") == owner,
                label .. ": one version of the road, [" .. roadsAt(graph, 5, 490) .. "] [" .. roadsAt(graph, 5, 500) .. "]")
        end
    end

    -- 舊載體排在原版後面、換算後整條讓給原版：之後才到的舊版副本仍要對到原版那條
    local lateOld = { dir = town, rows = { { name = "Town Way", width = 8, pts = LEGACY_PTS } } }
    local _, lateState, late = world({ vanilla, { dir = carrier, rows = stale }, lateOld }, { canonical, carrier, town },
        phys({ [town] = lower, [canonical] = upper }), { px = 0, py = 280 })
    assert(lateState == "applied" and roadsAt(late, 0, 250) == "Long Way" and roadsAt(late, 30, 490) == "Town Way",
        "an old copy after an old carrier keeps the map's own ground")
    -- 沒佔地的舊版副本：載體排前面或後面，都只剩現行那條
    for _, order in ipairs({ { lateOld, { dir = carrier, rows = stale }, vanilla }, { { dir = carrier, rows = stale }, lateOld, vanilla } }) do
        local _, state, graph = world(order, { order[1].dir, order[2].dir, canonical }, phys(), { px = 0, py = 280 })
        assert(state == "applied" and roadsAt(graph, 30, 490) == "" and roadsAt(graph, 30, 500) == "Translated Long Way",
            "only the current road is left when the old copy owns nothing, first=" .. order[1].dir)
    end

    -- 一張圖把 P 修成 Q、另一張圖帶 Q、原版 P 和 Q 都有：和原版裡 P、Q 誰先無關
    local P, Q = { name = "P", width = 8, pts = { 100, 150, 100, 450 } }, { name = "Q", width = 8, pts = { 200, 150, 200, 450 } }
    for _, rows in ipairs({ { P, Q }, { Q, P } }) do
        local pq = {}
        for k, v in pairs(bendPatch) do pq[k] = v end
        pq.geometryCount, pq.geometrySet = 2, { [nav.fingerprintKey(P)] = "official:1", [nav.fingerprintKey(Q)] = "official:2" }
        local _, state, graph = world({ { dir = city, rows = { { name = "Q", width = 8, pts = P.pts } } },
            { dir = town, rows = { { name = "Town Way", width = 8, pts = Q.pts } } }, { dir = canonical, rows = rows } },
            { city, town, canonical }, phys({ [town] = lower, [city] = lotSet("4:4-4 5:5-5") }),
            { patch = pq, px = 100, py = 200, qx = 100, qy = 400, repairs = { [city] = { [0] = { expectedPoints = P.pts, replacementPoints = Q.pts } } } })
        assert(state == "applied" and roadsAt(graph, 200, 250) == "Q" and roadsAt(graph, 200, 400) == "Town Way" and roadsAt(graph, 100, 250) == "P",
            "row order in the vanilla file must not drop a map road, first=" .. rows[1].name)
    end

    -- 整份照抄原版、一格也沒佔（Muldraugh 1993 型）：路網與原版相同，不多一條
    local _, _, plain = world({ vanilla }, { canonical }, phys(), nil)
    local _, copyState, copied = world({ { dir = town, rows = copyRows(official) }, vanilla }, { town, canonical }, phys(), nil)
    assert(copyState == "applied" and copied.segCount == plain.segCount and copied.nodeCount == plain.nodeCount, "a full copy adds nothing")

    -- 同名：兩邊都有路也只列一筆；原版整條被蓋住就列地圖的
    local _, sameCore = check("same name", { { dir = town, rows = longWay("Long Way") }, vanilla }, { town, canonical }, owned,
        { "applied", "Long Way", "Long Way" })
    assert(rowsNamed(sameCore, "Long Way") == 1, "same road, same name: one search row")
    local _, coveredCore = check("same name, covered", { { dir = town, rows = longWay("Long Way") }, vanilla }, { town, canonical },
        { [town] = lotSet("0:0-1 1:1-2") }, { "applied", "Long Way", "Long Way" })
    assert(rowsNamed(coveredCore, "Long Way") == 1, "the visible copy keeps the road searchable")

    -- 地圖自己的譯名只有它那筆有：照地圖上看到的名字要搜得到
    local _, localCore = check("local name", { { dir = town, rows = longWay("Long Way") }, vanilla }, { town, canonical }, owned,
        { "applied", "Long Way", "Town Name" }, { displayName = function(original, dir) return dir == town and "Town Name" or original end })
    assert(rowsNamed(localCore, "Town Name") == 1 and rowsNamed(localCore, "Long Way") == 1, "both names on the map stay searchable")

    -- 修成和另一條原版路 Q 一樣、又封了一小段：原版 Q 不得把它接回來，哪張圖先到都一樣
    local cutQ = { name = "Q", width = 8, pts = { 200, 150, 200, 300, 200, 303, 200, 450 } }
    local cutPatch = {}
    for k, v in pairs(bendPatch) do cutPatch[k] = v end
    cutPatch.geometryCount, cutPatch.geometrySet = 2, { [nav.fingerprintKey(P)] = "official:1", [nav.fingerprintKey(cutQ)] = "official:2" }
    local asP = { dir = city, rows = { { name = "Copy", width = 8, pts = P.pts } } }
    local intoQ = { dir = town, rows = { { name = "Town Way", width = 8, pts = P.pts } } }
    for _, pair in ipairs({ { asP, intoQ }, { intoQ, asP } }) do
        local _, state, graph = world({ pair[1], pair[2], { dir = canonical, rows = { P, cutQ } } }, { pair[1].dir, pair[2].dir, canonical }, phys(owned),
            { patch = cutPatch, px = 100, py = 200, qx = 100, qy = 290, repairs = { [town] = { [0] = { expectedPoints = P.pts, replacementPoints = cutQ.pts, navCut = { 1 } } } } })
        assert(state == "applied" and roadsAt(graph, 200, 299) == "Q" and roadsAt(graph, 200, 301) == "" and roadsAt(graph, 200, 304) == "Town Way",
            "a closed gap on a reshaped road stays closed, first=" .. pair[1].dir)
    end

    -- 路的端點剛好在格界上：隔壁格的地圖不算佔到這條路，別張圖蓋掉的路不得靠它的副本復活
    for _, stubPts in ipairs({ { 0, 150, 0, 300 }, { 0, 150, 0, 300, 0, 300 } }) do -- 重複的點也不算
    local stub = { name = "Stub", width = 8, pts = stubPts }
    local far = { name = "Far", width = 8, pts = { 1000, 150, 1000, 250 } }
    local stubPatch = {}
    for k, v in pairs(bendPatch) do stubPatch[k] = v end
    stubPatch.geometryCount, stubPatch.geometrySet = 2, { [nav.fingerprintKey(stub)] = "official:1", [nav.fingerprintKey(far)] = "official:2" }
    local _, stubState, stubGraph = world({ { dir = town, rows = { stub } }, { dir = canonical, rows = { stub, far } } }, { "Shadow", town, canonical },
        phys({ Shadow = upper, [town] = lower }), { patch = stubPatch, px = 1000, py = 160, qx = 1000, qy = 240 })
    assert(stubState == "applied" and roadsAt(stubGraph, 0, 200) == "", "a copy that only touches the border owns nothing, points=" .. #stubPts / 2)
    end

    -- 換掉的副本要退回額度：同樣的路帶兩份，搜得到的街名不能變少
    local longNames, longPatch = {}, {}
    for k, v in pairs(bendPatch) do longPatch[k] = v end
    longPatch.geometryCount, longPatch.geometrySet = 1000, {}
    for i = 1, 1000 do
        longNames[i] = { name = i .. string.rep("s", 596), width = 8, pts = { 100 * i, 100, 100 * i + 50, 100 } }
        longPatch.geometrySet[nav.fingerprintKey(longNames[i])] = "official:" .. i
    end
    local _, _, _, _, _, longCore = world({ { dir = town, rows = longNames, supplement = true }, { dir = canonical, rows = longNames } }, { town, canonical }, phys(),
        { patch = longPatch, px = 100, py = 100, qx = 150, qy = 100 })
    assert(#longCore.navStreetIndex() == 1000, "a dropped copy gives its name budget back, rows=" .. #longCore.navStreetIndex())
    -- 段數上限縮成最後剛好用滿的 6 段（原版 5＋補丁 1）：被換掉的那 3 段不能還算在裡面
    local twice = { dir = town, rows = { official[3], official[3], official[3] } }
    check("one map repeats a road", { { dir = city, rows = { official[3] } }, twice, vanilla }, { city, town, canonical },
        { [town] = lower, [city] = lower }, { "applied", "Long Way", "Long Way" }, { rawLimit = 12 })
    check("segment budget", { townCopy, vanilla }, { town, canonical }, nil, { "applied", "Town Way", "Town Way" }, { rawLimit = 6 })

    -- 地圖包的 noJunction 仍認得配對後的地圖版本：格內那個十字不相通、也沒有「找不到對應修正」
    local crossing = longWay("Town Way"); crossing[2] = { name = "Overpass", width = 6, pts = { -40, 400, 100, 400 } }
    local function hasNode(graph, x, y)
        for i = 1, graph.nodeCount do
            if math.abs(graph.nx[i] - x) < 0.01 and math.abs(graph.ny[i] - y) < 0.01 then return true end
        end
        return false
    end
    local joined = select(3, world({ { dir = town, rows = crossing }, vanilla }, { town, canonical }, phys(owned), nil))
    assert(hasNode(joined, 60, 400), "fixture: the crossing connects without noJunction")
    local _, _, split, _, splitPrints = world({ { dir = town, rows = crossing }, vanilla }, { town, canonical }, phys(owned),
        { repairs = { [town] = { [0] = { noJunction = { 1 }, expectedPoints = crossing[1].pts },
            [1] = { noJunction = { 0 }, expectedPoints = crossing[2].pts } } } })
    assert(not hasNode(split, 60, 400), "noJunction still separates the two roads")
    assert(not table.concat(splitPrints, "\n"):find("noJunction"), "every noJunction reference resolves")

    -- 換版本的切點不是路口：旁邊街道的端點在 1 格內也不得把它拖歪
    local near = longWay("Town Way"); near[2] = { name = "Side Road", width = 2, pts = { -0.8, 299.9, -40, 280 } }
    local bent = select(3, world({ { dir = town, rows = near }, vanilla }, { town, canonical }, phys(owned), nil))
    for s = 1, bent.segCount do
        if bent.sName[s] == "Town Way" or bent.sName[s] == "Long Way" then
            assert(bent.sx1[s] >= -0.01 and bent.sx2[s] >= -0.01, "the hand-over point moved to x=" .. math.min(bent.sx1[s], bent.sx2[s]))
        end
    end
    -- 旁邊那條的連續切點也釘住時，只有交接點自己也釘住才不會被吸過去
    near[2] = { name = "Side Road", width = 2, pts = { -2, 278, -2, 322 } }
    local beside = select(3, world({ { dir = town, rows = near }, vanilla }, { town, canonical }, phys(owned), nil))
    assert(roadsAt(beside, 0, 299) == "Long Way" and roadsAt(beside, 0, 301) == "Town Way", "a road alongside must not bend the hand-over point")

    -- 封路缺口緊貼格界、比路寬還短：兩個版本不得互相吸附把缺口補起來
    local _, _, gap = world({ townCopy, vanilla }, { town, canonical }, phys(owned), { px = 0, py = 280,
        repairs = { [town] = { [0] = { navCut = { 1 }, expectedPoints = official[3].pts,
            replacementPoints = { 0, 150, 0, 300, 0, 303, 0, 500, 60, 500, 60, 150 } } } } })
    assert(roadsAt(gap, 0, 299) == "Long Way" and roadsAt(gap, 0, 302) == "" and roadsAt(gap, 0, 304) == "Town Way",
        "a short closed gap at the hand-over must not be bridged")

    -- 不裁段（winnerOf＝nil）時，封掉的那段一樣不畫
    local open = nav.newBuild({ { name = "V", width = 8, pts = { 0, 100, 100, 100 }, twins = { 1, 2 } },
        { name = "M", width = 8, pts = { 0, 140, 50, 140, 100, 140 }, segRemoved = { true, false }, twins = { 1, 2 } } }, nil)
    while not nav.step(open, 100000) do end
    assert(roadsAt(open.graph, 25, 140) == "" and roadsAt(open.graph, 75, 140) == "M", "a closed section stays closed without cell owners")

    -- 自訂道路接在官方街道後面：配對的序號不變
    check("custom road", { townCopy, vanilla }, { town, canonical }, owned, { "applied", "Long Way", "Town Way" },
        { roads = { { usableBy = 1, road = { name = "Mine", pts = { -200, 100, -100, 100 }, segWidth = { 4 }, segSurface = { "paved" }, ends = { "free", "free" } } } } })
end
print("test_road_sources: PASS (vanilla, named/unknown carriers, complete copies, partial union, drift, physical maps, coverage, legacy carriers, real 42.20.4 carrier, same-signature map roads)")
