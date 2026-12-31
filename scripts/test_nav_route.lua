-- 導航路線核心（NavCore：cell gate／交點切割／端點吸附／A*）離線回歸測試。
-- 仿 test_layer_tail.lua：抽 _NavRoute.lua 的 navroute-core 標記區段離線跑
-- （區段純標準 Lua、零 stub；winnerOf 由測試注入）。
-- 用法：lua scripts/test_nav_route.lua
local srcPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_NavRoute.lua"

local file = assert(io.open(srcPath, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()

local body = assert(source:match("%-%- test:navroute%-core:start\n(.-)\n%-%- test:navroute%-core:end"),
    "找不到 navroute-core 測試區段")

local compile = loadstring or load
local mod = assert(compile(body .. "\nreturn NavCore\n", "navroute-core"))()

-- 建圖 helper：小 budget 分幀推進（驗證狀態機可中斷續跑）＋迴圈上限保險
local function buildAll(streets, winnerOf, budget)
    local b = mod.newBuild(streets, winnerOf)
    for _ = 1, 100000 do
        if mod.step(b, budget or 500) then return b.graph end
    end
    error("build 未在迴圈上限內完成")
end

local function route(g, sx, sy, tx, ty)
    return mod.findRoute(g, sx, sy, tx, ty)
end

local function patchFor(streets, targetSrc, tag)
    local geometrySet = {}
    local geometryCount = 0
    for i = 1, #streets do
        local street = streets[i]
        if street.src == targetSrc then
            geometryCount = geometryCount + 1
            geometrySet[mod.fingerprintKey(street)] = "fixture:" .. geometryCount
        end
    end
    return {
        schemaVersion = 1, tag = tag or "fixture", targetSrc = targetSrc,
        geometryCount = geometryCount, geometrySet = geometrySet,
        removeCount = 0, remove = {},
        addCount = 0, add = {},
        bridgeCount = 0, bridge = {},
        widthCount = 0, width = {},
        surfaceCount = 0, surface = {},
    }
end

local function assertRouteMetadata(r, label)
    assert(r, label .. "：route 存在")
    local segmentCount = #r.pts / 2 - 1
    assert(#r.segSurface == segmentCount, label .. "：segSurface 與 pts 段數對齊")
    assert(#r.segWidth == segmentCount, label .. "：segWidth 與 pts 段數對齊")
    assert(r.approachSurface == "unknown", label .. "：approachSurface 固定 unknown")
    assert(type(r.cost) == "number" and r.cost >= r.len, label .. "：cost 獨立且不小於幾何 len")
    assert(type(r.avoidPenalty) == "number" and r.avoidPenalty >= 0,
        label .. "：avoidPenalty 獨立非負")
    -- v4 additive：snapDist＝查詢起點到 pts[1]（起點 snap 投影點）的直線距離
    assert(type(r.snapDist) == "number" and r.snapDist >= 0 and r.snapDist < math.huge,
        label .. "：snapDist 有限非負")
    for i = 1, segmentCount do
        local surface = r.segSurface[i]
        assert(surface == "paved" or surface == "gravel" or surface == "dirt"
            or surface == "unknown", label .. "：surface 四態")
        assert(type(r.segWidth[i]) == "number" and r.segWidth[i] > 0
            and r.segWidth[i] < math.huge, label .. "：width 有限正數")
    end
end

-- 共用路口應優先接納附近端點，不得被附近支路拖離主線。
do
    local g = buildAll({
        { name = "A", src = "M", width = 5, pts = {0,0,10,0} },
        { name = "B", src = "M", width = 5, pts = {10,0,16,0,30,0,30,-30} },
        { name = "C", src = "M", width = 5, pts = {0,-15,9,-5} },
    })
    local r = mod.findRoute(g, 0, 0, 30, -30, nil, nil, nil, 12)
    assertRouteMetadata(r, "共用路口主線")
    for i = 1, #r.pts, 2 do
        if r.pts[i] < 29.5 then
            assert(math.abs(r.pts[i + 1]) < 1e-6, "共用路口不得被拖進附近支路")
        end
    end
    local branch = mod.findRoute(g, 0, -15, 30, -30, nil, nil, nil, 12)
    assertRouteMetadata(branch, "近端支路接入")
    assert(branch.snapDist < 1, "保留路口時不得使較小key的支路成為孤島")
end

-- 共用端點位於幹道之外時，仍須允許T字投影；不能用零距離self-map把它鎖死。
do
    local g = buildAll({
        { name = "Main", src = "M", width = 5, pts = {0,0,100,0} },
        { name = "B1", src = "M", width = 5, pts = {50,3,50,40} },
        { name = "B2", src = "M", width = 5, pts = {50,3,80,40} },
    })
    local r = mod.findRoute(g, 5, 0, 50, 35, nil, nil, nil, 12)
    assertRouteMetadata(r, "共用端點T字投影")
    assert(r.len < 90 and math.abs(r.ex - 50) < 1 and math.abs(r.ey - 35) < 1,
        "幹道外的共用端點仍須透過T字接線進入幹道")
end

do
    local g = buildAll({
        { name = "A", src = "M", width = 5, pts = {0,0,50,0} },
        { name = "B", src = "M", width = 5, pts = {50,0,50,-40} },
        { name = "C", src = "M", width = 5, pts = {49.5,3,10,30} },
    })
    local r = mod.findRoute(g, 50, -35, 15, 26, nil, nil, nil, 12)
    assertRouteMetadata(r, "小key端點接共用路口")
    assert((r.ex - 15)^2 + (r.ey - 26)^2 < 4,
        "孤立端點必須接入既有路口，而非把既有路口往外拉或斷開")
end

-- 優先接入路口會延長原有吸附鏈；鏈深不同的端點仍須解析到同一代表。
do
    local g = buildAll({
        { name = "A", src = "M", width = 5, pts = {0,0,-100,-100} },
        { name = "B", src = "M", width = 5, pts = {7,0,7,-100} },
        { name = "C", src = "M", width = 5, pts = {14,0,14,-100} },
        { name = "D", src = "M", width = 5, pts = {21,0,121,-100} },
        { name = "J1", src = "M", width = 5, pts = {0,7,0,107} },
        { name = "J2", src = "M", width = 5, pts = {0,7,-100,107} },
    }, nil, 1)
    local r = mod.findRoute(g, 121, -100, 0, 100, nil, nil, nil, 12)
    assertRouteMetadata(r, "多跳端點合流")
    assert(r.snapDist < 1, "長吸附鏈不能把車旁道路斷成孤島而改從114m外起錨")
end

-- 合流不能刪掉已存在的短路段；路口優先序也不得吸入同段的相鄰頂點。
do
    local streets = {
        { name = "OldLoopTail", src = "M", width = 5,
          pts = {10891.5,10241.5,10891.5,10294,10888.5,10299.5,10884,10304,10879,10306.5} },
        { name = "OldLoopCorner", src = "M", width = 5,
          pts = {10857.5,10417.5,10857.5,10325,10858,10320,10860,10317,10864,10314,10871,10310,10879,10306.5} },
        { name = "BarnWay", src = "M", width = 4,
          pts = {10818,10303,10853.5,10303,10862,10303,10865,10304,10868,10306,10871,10310} },
    }
    local function checkTurns(r, minCos, label)
        assertRouteMetadata(r, label)
        for i = 3, #r.pts - 2, 2 do
            local ax, ay = r.pts[i] - r.pts[i - 2], r.pts[i + 1] - r.pts[i - 1]
            local bx, by = r.pts[i + 2] - r.pts[i], r.pts[i + 3] - r.pts[i + 1]
            local length = math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by))
            assert(length > 0 and (ax * bx + ay * by) / length >= minCos - 1e-6,
                label .. "：不得因相鄰頂點合流而折返")
        end
    end
    local previous
    for _, budget in ipairs({1, 900}) do
        local g = buildAll(streets, nil, budget)
        local branch = mod.findRoute(g, 10830, 10303, 10857.5, 10400, nil, nil, nil, 12)
        checkTurns(branch, -0.5, "Barn接入OldLoop") -- 真Y字匯入約101°，不是U-turn
        local main = mod.findRoute(g, 10857.5, 10400, 10891.5, 10260, nil, nil, nil, 12)
        checkTurns(main, 0, "OldLoop主線")
        if previous then
            for j, r in ipairs({branch, main}) do
                assert(#r.pts == #previous[j].pts, "分幀預算不得改變路線幾何")
                for i = 1, #r.pts do
                    assert(math.abs(r.pts[i] - previous[j].pts[i]) < 1e-6,
                        "分幀預算不得改變接縫座標")
                end
            end
        end
        previous = {branch, main}
    end
end

-- root 解析的走鏈、環掃描與壓縮都要可中斷；結果不依 key 走訪順序。
do
    local function resolveAll(b, budget)
        b.phase = "resolve"
        local previousDone = 0
        for _ = 1, 100000 do
            local used = mod.stepResolve(b, budget)
            assert(used >= 0 and used <= budget, "吸附解析不得超出單次budget")
            local done = 0
            for _, mv in pairs(b.epMove) do if mv.done then done = done + 1 end end
            assert(done - previousDone <= budget, "路徑壓縮也必須按節點分攤budget")
            previousDone = done
            if b.phase == "cut" then return end
        end
        error("吸附解析未在界限內收斂")
    end
    local edges = {{10,10,20,10}, {20,10,30,10}, {30,10,10,10}, {40,10,10,10}, {50,10,40,10}}
    for _, reverse in ipairs({false, true}) do
        local b = mod.newBuild({}, nil)
        for i = 1, #edges do
            local e = edges[reverse and (#edges - i + 1) or i]
            mod.mapTo(b, e[1], e[2], e[3], e[4], 1)
        end
        resolveAll(b, 1)
        for _, mv in pairs(b.epMove) do
            assert(mv.x == 10 and mv.y == 10 and mv.done, "環與其上游必到同一個最小key代表")
        end
    end
    local b = mod.newBuild({}, nil)
    for i = 256, 1, -1 do mod.mapTo(b, i, 0, i - 1, 0, 1) end
    resolveAll(b, 1)
    for _, mv in pairs(b.epMove) do
        assert(mv.x == 0 and mv.y == 0 and mv.done, "256跳仍到共同根，不以固定跳數截斷")
    end
    local selfMap = mod.newBuild({}, nil)
    mod.mapTo(selfMap, 100, 100, 100.2, 100.1, 1)
    resolveAll(selfMap, 1)
    for _, mv in pairs(selfMap.epMove) do
        assert(mv.x == 100.2 and mv.y == 100.1, "同量化key保留投影座標，不誤判成無效循環")
    end
end

--------------------------------------------------------------------------------
-- 一、幾何原語
--------------------------------------------------------------------------------
do
    local d2, t = mod.projPointSeg(50, 10, 0, 0, 100, 0)
    assert(math.abs(d2 - 100) < 1e-9 and math.abs(t - 0.5) < 1e-9, "投影：中點垂距")
    d2, t = mod.projPointSeg(-10, 0, 0, 0, 100, 0)
    assert(t == 0 and math.abs(d2 - 100) < 1e-9, "投影：clamp 到起端")
    local ct, cu = mod.segCross(0, 0, 100, 0, 50, -50, 50, 50)
    assert(ct and math.abs(ct - 0.5) < 1e-9 and math.abs(cu - 0.5) < 1e-9, "交點：十字正中")
    assert(mod.segCross(0, 0, 100, 0, 0, 10, 100, 10) == nil, "交點：平行不交")
    -- 端點觸碰回 clamp 後切點（t≈0/1 子段由 stepCut 的 CUT_MERGE 門檻併回端點）
    ct, cu = mod.segCross(0, 0, 100, 0, 100, 0, 100, 100)
    assert(ct == 1 and cu == 0, "交點：端點觸碰回 clamp 切點")
    local buf = {}
    -- 切點落在 300 格街道覆蓋界（WorldMapStreet），不是 256 實體地塊界：鎖實際
    -- t 值＝兩個格網不得互換（修前按 256 對同一線段給 0.112/0.624）
    local n = mod.cellBoundaryTs(200, 10, 700, 10, buf)
    assert(n == 4 and buf[1] == 0 and buf[4] == 1
        and math.abs(buf[2] - 0.2) < 1e-12 and math.abs(buf[3] - 0.8) < 1e-12,
        "cell 切點：跨 300/600 兩界的實際 t＝0.2/0.8")
    n = mod.cellBoundaryTs(700, 10, 200, 10, buf)
    assert(n == 4 and math.abs(buf[2] - 0.2) < 1e-12 and math.abs(buf[3] - 0.8) < 1e-12,
        "cell 切點：反向線段仍回同一組升冪 t")
    n = mod.cellBoundaryTs(0, -700, 0, -200, buf)
    assert(n == 4 and math.abs(buf[2] - 0.2) < 1e-12 and math.abs(buf[3] - 0.8) < 1e-12,
        "cell 切點：負世界座標切在 -600/-300 街道格界")
end

-- key-space/resource hard gates：座標 q2/bucket 無碰撞、4096 點上限用線性 concat、
-- gate/node/pair counter 在數字 key 假設失效前 terminal error。
do
    assert(mod.geometryKey({ -32768, 0, -32767, 0 })
        and mod.geometryKey({ 262142.5, 0, 262143.5, 0 }),
        "limits：world coordinate 邊界合法（含 Real USA 這類超大世界）")
    assert(mod.geometryKey({ -32768.5, 0, 0, 0 }) == nil
        and mod.geometryKey({ 0, 0, 262144, 0 }) == nil,
        "limits：world coordinate 超界拒絕")
    -- quantKey 的 y 欄不跨欄：y 在範圍兩端、x 相鄰的點都是不同節點（舊乘數 200000 下 (0,67232) 撞 (0.5,-32768)）
    local edgeGraph = { nodeCount = 0, nodeByKey = {}, nx = {}, ny = {}, adjHead = {} }
    local seen = {}
    for _, p in ipairs({ { 0, 262143.5 }, { 0.5, -32768 }, { 1, 262143.5 }, { 1, 77823 }, { 1.5, 77823 },
        { 0, 67232 } }) do
        local idx = mod.graphNode(edgeGraph, p[1], p[2])
        assert(not seen[idx], "limits：量化 key 不碰撞 (" .. p[1] .. "," .. p[2] .. ")")
        seen[idx] = true
    end
    local maxPts = {}
    for i = 1, 4096 do
        maxPts[i * 2 - 1], maxPts[i * 2] = (i - 1) * 0.5, 0
    end
    local maxKey = mod.geometryKey(maxPts)
    assert(maxKey and maxKey:match("^4096:"), "limits：4096 點 geometryKey 線性組裝")

    local nodeGraph = { nodeCount = 262143, nodeByKey = {}, nx = {}, ny = {}, adjHead = {} }
    assert(not pcall(mod.graphNode, nodeGraph, 1, 1),
        "limits：graphNode 在 262144 前 terminal（邊 key＝lo*262144+hi）")

    local many = {}
    for s = 1, 33 do
        local pts = {}
        for i = 1, 4096 do
            pts[i * 2 - 1], pts[i * 2] = (i - 1) * 0.5, s
        end
        many[s] = { name = "G" .. s, src = "M", width = 1, pts = pts }
    end
    assert(not pcall(mod.newBuild, many, nil),
        "limits：raw segments 超過 131072 在 gate 前 terminal")
    local gateState = {
        gn = 262143, gx1 = {}, gy1 = {}, gx2 = {}, gy2 = {}, gsid = {},
        gwidth = {}, gsurface = {}, buck = {}, bkeys = {}, bn = 0,
        padTol = 0, peakBucket = 0, bucketReferenceCount = 0,
        epStreet = {}, junction = {},
        epOrd = {}, epOrdCount = 0, epLink = {},
    }
    assert(not pcall(mod.gateEmit, gateState, 0, 0, 1, 0, 1, 1, "paved"),
        "limits：gate segment key-space 在 262144 前 terminal")

    local dense = mod.newBuild({
        { name = "A", src = "M", pts = { 0, 0, 60, 1 } },
        { name = "B", src = "M", pts = { 0, 1, 60, 0 } },
        { name = "C", src = "M", pts = { 30, -1, 30, 2 } },
    }, nil)
    for _ = 1, 20 do
        if dense.phase == "pairs" then break end
        mod.step(dense, 1)
    end
    dense.pairWork = 100000
    assert(not pcall(mod.step, dense, 10),
        "limits：unique pair work 超過 100k terminal，不長期 building")
    local scanCap = mod.newBuild({
        { name = "S1", src = "M", pts = { 0, 0, 10, 0 } },
        { name = "S2", src = "M", pts = { 0, 1, 10, 1 } },
    }, nil)
    for _ = 1, 10 do
        if scanCap.phase == "pairs" then break end
        mod.step(scanCap, 1)
    end
    scanCap.pairScanWork = 1e15 -- 驗的是「有上限、超過就中止」，不綁上限數值
    assert(not pcall(mod.step, scanCap, 10),
        "limits：pair scan 超過上限 terminal（含同街/duplicate）")
    assert(not pcall(mod.addCut, { cutRecords = 131072, cuts = {} }, 1, 0.5, 0, 0),
        "limits：cut records 超過上限 terminal")
    local perSegCuts = {}
    for i = 1, 128 do perSegCuts[i] = { t = i } end
    assert(not pcall(mod.addCut, {
        cutRecords = 0, cuts = { [1] = perSegCuts }, maxCutsPerSegment = 128,
    }, 1, 0.5, 0, 0), "limits：單 segment cuts 超過 128 terminal")
    assert(not pcall(mod.mapTo, { epMoveCount = 65536, epMove = {}, epKeys = {} },
        0, 0, 1, 1, 1), "limits：endpoint moves 超過上限 terminal")
    local bucketCap = mod.newBuild({
        { name = "bucket", src = "M", pts = { 0, 0, 10, 0 } },
    }, nil)
    bucketCap.bucketReferenceCount = 2097152
    assert(not pcall(mod.step, bucketCap, 2),
        "limits：bucket references 超過上限 terminal")
    -- 查詢工作量上限：小路網 250k；大路網＝4×(節點＋邊)；超過的那一步拋錯（查詢收成無路，見下方「十一之二」）
    local small = mod.newQuery({ nodeCount = 5000, edgeCount = 12000 })
    local large = mod.newQuery({ nodeCount = 84742, edgeCount = 192492 })
    assert(small.limit == 250000 and large.limit == 4 * (84742 + 192492), "limits：查詢上限隨路網放大")
    small.n = small.limit
    assert(not pcall(mod.queryStep, small, 1), "limits：單次 route query work 超過上限 terminal")
end

--------------------------------------------------------------------------------
-- 二、十字連通（vanilla 市區主流畫法：兩街中段互穿；X 不連＝市區癱瘓）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "H", src = "M", pts = { 0, 100, 200, 100 } },
        { name = "V", src = "M", pts = { 100, 0, 100, 200 } },
    }, nil, 37) -- 質數小 budget：驗證跨階段中斷續跑
    local r = route(g, 10, 100, 100, 190)
    assert(r, "十字：可尋路")
    assert(r.len > 165 and r.len < 195, "十字：長度 ≈180，實得 " .. tostring(r.len))
end

--------------------------------------------------------------------------------
-- 三、T 字端點吸附（codex review 指定案例：支路端點距主線 1.0 格——投影切點與
-- 支路端點超出 0.5 格量化，必須靠 epMove 吸附才連通）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Main", src = "M", pts = { 0, 100, 200, 100 } },
        { name = "Branch", src = "M", pts = { 50, 101, 50, 180 } },
    }, nil)
    local r = route(g, 10, 100, 50, 170)
    assert(r, "T 字：端點離主線 1 格仍連通")
    assert(r.len > 100 and r.len < 122, "T 字：長度 ≈110，實得 " .. tostring(r.len))
end

--------------------------------------------------------------------------------
-- 四、跨街近端點互吸合流（0.36 格斷口跨量化格；互吸交換不收斂的回歸守護——
-- 合流必須單向往小 key 根）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "A", src = "M", pts = { 0, 0, 50, 0 } },
        { name = "B", src = "M", pts = { 50.3, 0.2, 100, 0 } },
    }, nil)
    local r = route(g, 10, 0, 90, 0)
    assert(r, "端點合流：0.36 格斷口連通")
    assert(r.len > 75 and r.len < 85, "端點合流：長度 ≈80，實得 " .. tostring(r.len))
end

--------------------------------------------------------------------------------
-- 五、長段近端 T 字（比例邊距盲區回歸：500 格幹道、支路投影距幹道端點 5 格
-- ——舊比例判定 2%＝10 格會誤入端點分支漏切）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Hwy", src = "M", pts = { 0, 0, 500, 0 } },
        { name = "Spur", src = "M", pts = { 5, 1, 5, 80 } },
    }, nil)
    local r = route(g, 490, 0, 5, 70)
    assert(r, "長段近端 T：連通")
    assert(r.len > 545 and r.len < 565, "長段近端 T：長度 ≈555，實得 " .. tostring(r.len))
end

--------------------------------------------------------------------------------
-- 六、cell gate：勝出過濾裁段／勝者保留／fail-open（多來源 fixture——
-- claude review：抽取遍歷所有來源、gate 按 cell 勝出裁）
--------------------------------------------------------------------------------
do
    local streets = {
        -- 900 格＝跨 300 格街道格 0/1/2，敗者落在正中格（首尾兩格都留）
        { name = "Long", src = "A", pts = { 0, 10, 900, 10 } },
        { name = "BOnly", src = "B", pts = { 310, 40, 590, 40 } }, -- 街道格 1 內
    }
    local winner = function(cx, cy)
        if cx == 1 and cy == 0 then return "B" end
        return "A"
    end
    local g = buildAll(streets, winner)
    assert(route(g, 10, 10, 890, 10) == nil, "gate：敗者中段被裁＝斷連")
    local rb = route(g, 320, 40, 580, 40)
    assert(rb and rb.len > 250 and rb.len < 270, "gate：勝者段保留可尋路")
    local g2 = buildAll(streets, nil)
    local r2 = route(g2, 10, 10, 890, 10)
    assert(r2 and r2.len > 860 and r2.len < 900, "gate：fail-open 全段保留")
    -- 未知來源（src=nil，byIndex 兜底收入的翻譯 MOD 全量容器）：winnerOf 有效
    -- 時必須 fail-open 不裁——漏此分支＝LangFor42 環境整份路網被裁光（回歸）
    local g3 = buildAll({
        { name = "ZhAll", src = nil, pts = { 0, 10, 900, 10 } },
    }, winner)
    local r3 = route(g3, 10, 10, 890, 10)
    assert(r3 and r3.len > 860 and r3.len < 900, "gate：src=nil fail-open 不裁")
    -- SP carrier dir 回歸（codex review）：LangFor42 的 'Riverside, KY' 在 SP
    -- 會進 lot dirs、byRel 命中成 src——但該 dir 無 lotheader＝無裁決立場，
    -- winnerOf 三參契約（src 在該街道格無 lot → 回 nil fail-open）必須傳遞 src
    local seenSrc = nil
    local carrierWinner = function(cx, cy, src)
        seenSrc = src
        if src == "Riverside, KY" then return nil end -- 模擬 carrier：無 lotheader
        return "Muldraugh, KY"
    end
    local g4 = buildAll({
        { name = "ZhAll2", src = "Riverside, KY", pts = { 0, 10, 900, 10 } },
    }, carrierWinner)
    assert(seenSrc == "Riverside, KY", "gate：winnerOf 收到第三參 src")
    local r4 = route(g4, 10, 10, 890, 10)
    assert(r4 and r4.len > 860 and r4.len < 900, "gate：carrier src fail-open 不裁")
end

--------------------------------------------------------------------------------
-- 六之一、300 格覆蓋切點不是懸空端點（AutoDrive 0915 Elder Road 回報）：gate 在
-- 格界切出的中間點若當成街道端點去吸附，會被拖到附近路口，同街整段跟著歪。
-- 真座標：Main St 在 y=11400 的切點被拖到 9 格外的 Echo Creek 端點，Elder 西端
-- 串鏈跟過去，整條 Elder 變成斜穿草地的 (3599,11409)→(3898,11399.5)。
--------------------------------------------------------------------------------
do
    local keepAll = function(_, _, src) return src end
    -- 路線逐段取樣，落在 x∈(lo,hi) 的點必須在 y=yc±1 內（路線不得離開該路）
    local function assertOnRow(r, lo, hi, yc, label)
        local sampled = 0
        for i = 1, #r.pts - 2, 2 do
            local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
            for k = 0, 20 do
                local x, y = x0 + (x1 - x0) * k / 20, y0 + (y1 - y0) * k / 20
                if x > lo and x < hi then
                    sampled = sampled + 1
                    assert(math.abs(y - yc) < 1, label .. "：路線離路 (" .. x .. "," .. y .. ")")
                end
            end
        end
        assert(sampled > 0, label .. "：路線有經過受測路段")
    end
    local elder = {
        { name = "Main St", src = "M", width = 5, pts = { 3599.5, 10929, 3599.5, 11409 } },
        { name = "Echo Creek Road", src = "M", width = 5, pts = { 3592, 11422, 3599, 11409 } },
        { name = "Elder Road", src = "M", width = 5, pts = { 3602, 11399.5, 3898, 11399.5 } },
        { name = "Johannes Road", src = "M", width = 5, pts = { 3900.5, 11263, 3900.5, 11599 } },
    }
    local g = buildAll(elder, keepAll)
    local r = mod.findRoute(g, 3651, 11400, 3890, 11399.5, nil, nil, nil, 12)
    assert(r and r.snapDist < 1, "覆蓋切點：Elder 路上起錨不被接到 7 格外斜線，實得 "
        .. tostring(r and r.snapDist))
    assertOnRow(r, 3605, 3895, 11399.5, "覆蓋切點：Elder 東行")
    local through = mod.findRoute(g, 3595, 11416, 3900.5, 11500, nil, nil, nil, 12)
    assert(through, "覆蓋切點：Echo Creek→Elder→Johannes 連通")
    assertOnRow(through, 3605, 3895, 11399.5, "覆蓋切點：Echo Creek 接 Elder")
    local mainEcho = mod.findRoute(g, 3599.5, 11000, 3592, 11422, nil, nil, nil, 12)
    assert(mainEcho and mainEcho.len < 430, "覆蓋切點：Main St 南端仍接 Echo Creek")

    -- 雙向分隔道路兩線距 8 格（KY-79 形狀）：一線在格界的切點落在另一線吸附容差內，
    -- 舊制每 300 格把切點拖到對向車道＝路線斜穿中央分隔帶。
    local dual = buildAll({
        { name = "KY-79 W", src = "M", width = 6, pts = { 1870, 7000, 1870, 8900 } },
        { name = "KY-79 E", src = "M", width = 6, pts = { 1878, 7000, 1878, 8900 } },
    }, keepAll)
    for _, ends in ipairs({ { 7650, 8350 }, { 8350, 7650 } }) do
        local rd = mod.findRoute(dual, 1878, ends[1], 1878, ends[2], nil, nil, nil, 12)
        assert(rd and math.abs(rd.len - 700) < 1, "覆蓋切點：分隔道路直行 700m，實得 "
            .. tostring(rd and rd.len))
        for i = 1, #rd.pts, 2 do
            assert(math.abs(rd.pts[i] - 1878) < 1, "覆蓋切點：不斜穿中央分隔帶，x=" .. rd.pts[i])
        end
    end

    -- 反面：前一子段被勝出過濾裁掉時，後段起點是真斷口（MOD 地圖接縫），仍須能吸附接線；
    -- 路線必須真的走到 ModRoad 上（只驗長度會被「終點改吸幹道＋越野接線」騙過）。
    local seam = buildAll({
        { name = "Vanilla", src = "A", width = 5, pts = { 0, 0, 900, 0 } },
        { name = "ModRoad", src = "B", width = 5, pts = { 10, 2, 297, 2 } },
    }, function(cx, _, src)
        if cx == 0 then return "B" end
        return src == "B" and nil or "A"
    end)
    local rs = mod.findRoute(seam, 800, 0, 20, 2, nil, nil, nil, 12)
    assert(rs and rs.snapDist < 1 and math.abs(rs.pts[#rs.pts - 1] - 20) < 1
        and math.abs(rs.pts[#rs.pts] - 2) < 1,
        "覆蓋切點：被裁接縫的切點仍接上 MOD 道路")

    -- 支路端點正對切點（Taffy Lane 形狀：路口剛好在格界）：兩側子段的投影都夾在
    -- 切點上，不能兩邊都推給鄰段而斷連；終點須落在支路上而不是改吸幹道。
    local tee = buildAll({
        { name = "Trunk", src = "M", width = 6, pts = { 0, 0, 900, 0 } },
        { name = "Branch", src = "M", width = 5, pts = { 300, 4, 300, 100 } },
    }, keepAll)
    local rt = mod.findRoute(tee, 100, 0, 300, 90, nil, nil, nil, 12)
    assert(rt and rt.len < 300 and math.abs(rt.pts[#rt.pts] - 90) < 1,
        "覆蓋切點：正對切點的支路仍接上幹道")

    -- 支路端點離切點不到 CUT_MERGE（0.25）且垂足跨 0.5 格量化（review 反例）：段內另切會被
    -- stepCut 併回切點、投影又落在另一個量化格，支路成孤島；須直接接在切點節點上。
    local sub = buildAll({
        { name = "Trunk", src = "M", width = 5, pts = { 200, 0.2499, 400, 2.2499 } },
        { name = "Branch", src = "M", width = 5, pts = { 299.98, 5.2497, 299.98, 60 } },
    }, keepAll)
    local rs = mod.findRoute(sub, 220, 0.4499, 299.98, 59, nil, nil, nil, 12)
    assert(rs and rs.snapDist < 1 and math.abs(rs.pts[#rs.pts] - 59) < 1,
        "覆蓋切點：格內垂足的支路仍接上幹道（不成孤島）")
end

--------------------------------------------------------------------------------
-- 六之二、街道覆蓋格（300）× 實體地塊格（256）契約：抽 production
-- makeWinnerOf 接在 navroute-core 之後編譯——floor/STREET_CELL/LOT_CELL 全讀
-- production，測試不手抄常數（任一格網漂移即被本區段的實際數值斷言抓到）。
-- 佔格判定鏡像 MapFiles.postLoad:120-134：lx=floor(cx*300/256)、ly 同理，該
-- dir 需同時有 lx_ly 與 (lx+1)_(ly+1).lotheader 才算佔住這個 300 格街道格。
-- 全域 map priority 缺失/拋錯/形狀錯誤仍 terminal；per-cell 未佔格＝fail-open。
--------------------------------------------------------------------------------
do
    local winnerBody = assert(source:match(
        "%-%- test:nav%-winner:start\n(.-)\n%-%- test:nav%-winner:end"),
        "找不到 makeWinnerOf production 區段")
    local prelude = [[
local Core = {}
local lotSet = {}
local function fileExists(path) return lotSet[path] == true end
local function addLots(dir, cx0, cx1, cy0, cy1)
    for cx = cx0, cx1 do
        for cy = cy0, cy1 do
            lotSet["media/maps/" .. dir .. "/" .. cx .. "_" .. cy .. ".lotheader"] = true
        end
    end
end
]]
    local makeWinner, winnerCore, addLots = assert(compile(
        body .. "\n" .. prelude .. winnerBody .. "\nreturn makeWinnerOf, Core, addLots",
        "winner-factory"))()

    local fn, err = makeWinner()
    assert(fn == nil and err, "winner：getLoadedMapDirs 缺失須失敗")
    winnerCore.getLoadedMapDirs = function() error("boom") end
    fn, err = makeWinner()
    assert(fn == nil and err, "winner：priority provider throw 須失敗")
    winnerCore.getLoadedMapDirs = function() return { A = 1, B = 1 } end
    fn, err = makeWinner()
    assert(fn == nil and err, "winner：duplicate priority index 須失敗")

    -- 佔格＝對角兩 lot 齊備。街道格 (0,0) → lx,ly=0 → 需 0_0 與 1_1；只有 0_0
    -- ＝該 dir 只鋪到 300 格的一角，正是 Tikitown 邊緣被誤判成佔格的形狀
    winnerCore.getLoadedMapDirs = function() return { A = 1 } end
    addLots("A", 0, 0, 0, 0)
    fn = assert(makeWinner())
    assert(fn(0, 0, nil) == nil and fn(0, 0, nil) == nil,
        "winner：單一 lx_ly lot 不足以佔住 300 街道格（重複查詢同答）")
    addLots("A", 1, 1, 1, 1)
    fn = assert(makeWinner())
    assert(fn(0, 0, nil) == "A" and fn(0, 0, nil) == "A",
        "winner：lx_ly 與對角 (lx+1)_(ly+1) 齊備才佔格（重複查詢同答）")
    assert(fn(99, 99, "Carrier") == nil,
        "winner：carrier src 無 lot 仍 per-cell fail-open")

    -- 負街道格用 floor 而非截斷：(-1,-1) → lx,ly=floor(-1*300/256)=-2，需
    -- -2_-2 配 -1_-1；截斷會算成 -1 而去要 0_0，把負座標地圖包整片誤判
    winnerCore.getLoadedMapDirs = function() return { Negative = 1 } end
    addLots("Negative", -2, -2, -2, -2)
    fn = assert(makeWinner())
    assert(fn(-1, -1, nil) == nil, "winner：負街道格對角另一塊缺失＝未佔格")
    addLots("Negative", -1, -1, -1, -1)
    fn = assert(makeWinner())
    assert(fn(-1, -1, nil) == "Negative", "winner：負街道格取 floor（-2_-2 配 -1_-1）")

    -- Tikitown 型跨圖幹道（真座標最小 fixture，非整份 Workshop）：KY 163 在
    -- x=7003，MOD 重畫到 y=7801、原版線續到 8150；MOD lot 覆蓋 cx 25..30 ×
    -- cy 26..30（y 到 7936）。街道格 (23,25) 需 26_29+27_30＝MOD 佔格（勝）；
    -- (23,26) 需 26_30+27_31，27_31 不存在＝MOD 未佔格 → 原版幹道保留。修前按
    -- 256 實體格裁，MOD 只憑邊緣 lot 27_30 就吃掉 y 7680..7936，原版線被裁出
    -- 7801..7936 的 135 格空洞（橋接已撤回＝直接不可達），跨圖導航整段斷掉。
    local TIKI, VAN = "Tikitown", "Muldraugh, KY"
    winnerCore.getLoadedMapDirs = function() return { [TIKI] = 1, [VAN] = 2 } end
    addLots(TIKI, 25, 30, 26, 30)
    addLots(VAN, 20, 40, 20, 40)
    local wof = assert(makeWinner())
    local g = buildAll({
        { name = "KY-163", src = TIKI, width = 8, pts = { 7003, 7568.5, 7003, 7584, 7003, 7801 } },
        { name = "KY-163", src = VAN, width = 8, pts = { 7003, 7569, 7003, 8150 } },
        -- 原版支路整條落在 MOD 真正佔住的街道格 (23,25) 內＝敗者，仍須裁掉
        { name = "Vanilla Spur", src = VAN, width = 6, pts = { 7003, 7600, 7150, 7600 } },
    }, wof)
    for _, ends in ipairs({ { 7700, 8100 }, { 8100, 7700 } }) do
        local r = route(g, 7003, ends[1], 7003, ends[2])
        assertRouteMetadata(r, "Tikitown 跨圖幹道")
        assert(math.abs(r.len - 400) < 1e-6,
            "Tikitown：MOD→原版接線後直達 400 格，實得 " .. tostring(r.len))
        assert(math.abs(r.pts[1] - 7003) < 1e-6 and math.abs(r.pts[2] - ends[1]) < 1e-6
            and math.abs(r.pts[#r.pts - 1] - 7003) < 1e-6
            and math.abs(r.pts[#r.pts] - ends[2]) < 1e-6,
            "Tikitown：路線兩端貼合查詢位置，不靠遠距離接線掩蓋斷路")
    end
    local spur = route(g, 7003, 7700, 7140, 7600)
    assertRouteMetadata(spur, "Tikitown 敗者支路")
    for i = 1, #spur.pts, 2 do
        assert(math.abs(spur.pts[i] - 7003) < 2,
            "Tikitown：MOD 真正佔格內的原版敗者支路仍被裁，修復不得一律放行")
    end
end
--------------------------------------------------------------------------------
-- 七、斷連兩島 → nil（snap 各自命中但 A* 無路；不可錯給直線假路徑）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "I1", src = "M", pts = { 0, 0, 50, 0 } },
        { name = "I2", src = "M", pts = { 1000, 0, 1050, 0 } },
    }, nil)
    assert(route(g, 10, 0, 1040, 0) == nil, "兩島：不可達回 nil")
end

--------------------------------------------------------------------------------
-- 八、distToRoute 增量投影（偏航檢測的量測面）
--------------------------------------------------------------------------------
do
    local g = buildAll({ { name = "S", src = "M", pts = { 0, 0, 100, 0 } } }, nil)
    local r = route(g, 0, 0, 100, 0)
    assert(r, "直線：可尋路")
    local d = mod.distToRoute(r, 50, 10, 1)
    assert(math.abs(d - 10) < 0.6, "distToRoute：偏距 10，實得 " .. tostring(d))
    local d2v = mod.distToRoute(r, 30, 0.2, 1)
    assert(d2v < 0.6, "distToRoute：路上點 ≈0")
end

--------------------------------------------------------------------------------
-- 九、複合吸附×交點座標一致（codex 執行反例回歸：支路穿越主線且端點在主線
-- 附近被吸附——切點若在移動後幾何上重插 t，同一交點會分裂成兩節點）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Main", src = "M", pts = { 0, 10, 100, 10 } },
        { name = "Cross", src = "M", pts = { 50, 9.3, 50, 80 } }, -- 端點距主線 0.7、穿越主線
    }, nil)
    local r = route(g, 5, 10, 50, 70)
    assert(r, "複合吸附：交點不分裂、可尋路")
    assert(r.len > 100 and r.len < 115, "複合吸附：長度 ≈105，實得 " .. tostring(r.len))
end

--------------------------------------------------------------------------------
-- 十、跨桶 T 字（codex 反例回歸：主線 y=-1、支路端點 y=0 分居 64 格桶界，
-- 配對 bucket 未外擴 T_TOL 時永不相遇）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Main", src = "M", pts = { 0, -1, 200, -1 } },
        { name = "Spur", src = "M", pts = { 80, 0, 80, 60 } },
    }, nil)
    local r = route(g, 10, -1, 80, 50)
    assert(r, "跨桶 T 字：bucket 外擴後連通")
end

--------------------------------------------------------------------------------
-- 十一、budget 硬上限（codex 反例回歸：單一密集桶不可原子跑完——step(b,1)
-- 必須在 pairs 階段留下桶內游標中斷點）
--------------------------------------------------------------------------------
do
    local streets = {}
    for i = 1, 14 do -- 14 條街同桶交錯：C(14,2)=91 對
        if i % 2 == 1 then
            streets[#streets + 1] = { name = "H" .. i, src = "M", pts = { 0, i * 4, 60, i * 4 } }
        else
            streets[#streets + 1] = { name = "V" .. i, src = "M", pts = { i * 4, 0, i * 4, 60 } }
        end
    end
    local b = mod.newBuild(streets, nil)
    local sawPairCursor = false
    for _ = 1, 200000 do
        if mod.step(b, 1) then break end
        if b.phase == "pairs" and b.pii then sawPairCursor = true end
    end
    assert(b.phase == "done", "budget=1：最終完成")
    assert(sawPairCursor, "budget=1：pairs 桶內游標曾中斷（硬上限生效）")
    local r = route(b.graph, 2, 4, 56, 4)
    assert(r, "budget=1：分幀建圖結果可尋路")
end

--------------------------------------------------------------------------------
-- 十一之二、超大世界的查詢收尾（Real USA）：工作量超過上限＝這次無路、不是引擎錯誤（不能停用整局導航）；
-- 起訖候選不在同一塊路網＝不跑 A* 直接無路（Real USA 874 塊，跨塊查詢一次 29 萬步）；
-- ALT 地標掛上後成本跟直線下界一模一樣（只是少走）。
--------------------------------------------------------------------------------
do
    local streets = {}
    for i = 0, 6 do
        streets[#streets + 1] = { name = "H" .. i, src = "M", pts = { 0, i * 100, 600, i * 100 } }
        streets[#streets + 1] = { name = "V" .. i, src = "M", pts = { i * 100, 0, i * 100, 600 } }
    end
    streets[#streets + 1] = { name = "Diag", src = "M", width = 4, pts = { 0, 0, 300, 290 } }
    streets[#streets + 1] = { name = "IslandA", src = "M", pts = { 5000, 5000, 5400, 5000 } }
    streets[#streets + 1] = { name = "IslandB", src = "M", pts = { 5000, 5300, 5400, 5300 } }
    local g = buildAll(streets, nil)
    assert(g.compCount == 3 and g.comp[1] and g.compBig, "十一之二：三塊路網（格子＋兩個孤島），實得 "
        .. tostring(g.compCount))

    local q = mod.routeQuery(g, 10, 0, 590, 600, nil, nil, nil, 3, nil, nil, 0)
    q.query.limit = q.query.n + 5
    assert(mod.queryRun(q, math.huge) and q.exhausted and q.route == nil and q.err == nil,
        "十一之二：超量＝exhausted 無路，不帶 err（呼叫端不停用引擎）")
    local r, err = mod.findRoute(g, 10, 0, 590, 600)
    assert(r and not err, "十一之二：同一張圖照常算得到")

    q = mod.routeQuery(g, 5010, 5000, 5390, 5300, nil, nil, nil, 3, nil, nil, 0)
    assert(q.done and q.route == nil and q.err == nil and q.phase == "done",
        "十一之二：起訖不同塊＝開查詢時就收成無路，不進 A*")
    assert(q.query.n < 100, "十一之二：跨塊查詢只花 snap 的工作量，實得 " .. q.query.n)
    q = mod.routeQuery(g, 5010, 5000, 5390, 5000, nil, nil, nil, 3, nil, nil, 0)
    assert(not q.done and mod.queryRun(q, math.huge) and q.route, "十一之二：同塊照常進 A*")

    local plain = {}
    local seed = 777
    local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n end
    local pairsList = {}
    for i = 1, 60 do
        pairsList[i] = { rnd(600), rnd(600), rnd(600), rnd(600), (i % 2 == 0) and 12 or 3 }
        local p = pairsList[i]
        local pr = mod.findRoute(g, p[1], p[2], p[3], p[4], nil, nil, nil, p[5])
        plain[i] = pr and pr.cost or -1
    end
    local job = mod.newAltJob(g)
    local ticks = 0
    while not mod.stepAlt(job, 50) do
        ticks = ticks + 1
        assert(ticks < 100000, "十一之二：地標工作要做得完")
    end
    assert(job.D[8], "十一之二：8 張地標表")
    g.altD = job.D
    for i, p in ipairs(pairsList) do
        local ar = mod.findRoute(g, p[1], p[2], p[3], p[4], nil, nil, nil, p[5])
        assert(math.abs((ar and ar.cost or -1) - plain[i]) < 1e-9,
            "十一之二：ALT 成本須等於直線下界 #" .. i .. " " .. tostring(ar and ar.cost) .. " vs " .. plain[i])
    end
    -- 兩個查詢交錯推進、每次 1 單位（分割畫面兩位玩家、分享路線同時在背景算）：工作區與 ALT 常數各自獨立，
    -- 結果等於各自同步算（不同權重、一個帶避讓圈）
    local A = { 10, 0, 590, 600, nil, nil, nil, 3, nil, nil, 0 }
    local B = { 590, 10, 5, 590, 300, 300, 40, 12, nil, nil, 0 }
    local qa = mod.routeQuery(g, A[1], A[2], A[3], A[4], A[5], A[6], A[7], A[8], A[9], A[10], A[11])
    local qb = mod.routeQuery(g, B[1], B[2], B[3], B[4], B[5], B[6], B[7], B[8], B[9], B[10], B[11])
    local da, db, steps = qa.done, qb.done, 0
    while not (da and db) do
        if not da then da = mod.queryRun(qa, 1) end
        if not db then db = mod.queryRun(qb, 1) end
        steps = steps + 1
        assert(steps < 1000000, "十一之二：交錯查詢要做得完")
    end
    assert(steps > 10, "十一之二：交錯查詢確實分成很多片")
    for _, it in ipairs({ { qa.route, A }, { qb.route, B } }) do
        local want = mod.findRoute(g, it[2][1], it[2][2], it[2][3], it[2][4], it[2][5], it[2][6], it[2][7],
            it[2][8], it[2][9], it[2][10], it[2][11])
        local got = it[1]
        assert(got and want and got.cost == want.cost and #got.pts == #want.pts,
            "十一之二：交錯推進的結果等於同步算")
        for k = 1, #want.pts do assert(got.pts[k] == want.pts[k], "十一之二：交錯推進的路線逐點相同") end
    end
    g.altD = nil
end

--------------------------------------------------------------------------------
-- 十二、同 graph 連續兩次 findRoute 一致（A* 臨時注入回滾回歸：reached 路徑
-- 的回滾＋generation stamp 重用是最易寫錯處）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "H", src = "M", pts = { 0, 100, 200, 100 } },
        { name = "V", src = "M", pts = { 100, 0, 100, 200 } },
    }, nil)
    local r1 = route(g, 10, 100, 100, 190)
    local r2 = route(g, 10, 100, 100, 190)
    assert(r1 and r2, "連續尋路：兩次都成功")
    assert(math.abs(r1.len - r2.len) < 1e-6, "連續尋路：結果一致（回滾乾淨）")
    local r3 = route(g, 100, 10, 190, 100) -- 不同起終再驗一次
    assert(r3 and r3.len > 165 and r3.len < 195, "連續尋路：異參第三次正常")
end

--------------------------------------------------------------------------------
-- 十三、終點次近候選（codex review：最近段是孤島、次近段可達不可回 nil）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Main", src = "M", pts = { 0, 0, 300, 0 } },
        { name = "Island", src = "M", pts = { 100, 30, 140, 30 } }, -- 孤島（不連 Main）
    }, nil)
    -- 目標 (120,25)：距孤島 5、距 Main 25——最近孤島、次近主網
    local r = route(g, 10, 0, 120, 25)
    assert(r, "終點候選：孤島最近時仍取可達次近段")
    -- 起點在 Main 上，孤島與 Main 斷連：可達路線終錨必在 Main（y=0）
    assert(math.abs(r.ey - 0) < 1.0, "終點候選：終錨落在可達主網")
end

--------------------------------------------------------------------------------
-- 十四、Railroad 謂詞（英文 token／幾何簽名／真街道不誤殺）
--------------------------------------------------------------------------------
do
    assert(mod.isRailroadStreet("Northern Railroad (Muldraugh - Valley Station)", 0, 0),
        "railroad：英文 token 命中")
    assert(mod.isRailroadStreet("南方鐵路（馬爾卓）", 12664.5, 4476.5),
        "railroad：譯名下幾何簽名命中（vanilla 首點）")
    assert(not mod.isRailroadStreet("Railway St", 500, 500), "railroad：Railway St 不誤殺")
    assert(not mod.isRailroadStreet("鐵路街", 500, 500), "railroad：中文真街道不誤殺")
    -- 42.21 原版 RAILROAD_STRINGS 含 "Branch Line"；E2E branchline-sp 實地為 industry_railroad 鐵軌
    assert(mod.isRailroadStreet("Old Muldraugh Station Branch Line", 0, 0), "railroad：Branch Line 英文 token 命中")
    assert(mod.isRailroadStreet("旧马尔德劳车站支线", 11899, 10640), "railroad：Branch Line 譯名下首點簽名命中")
end

--------------------------------------------------------------------------------
-- 十五、負座標世界（bucket/quant key 偏移回歸：地圖包負世界座標合法）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "H", src = "M", pts = { -500, -300, -100, -300 } },
        { name = "V", src = "M", pts = { -300, -500, -300, -100 } },
    }, nil)
    local r = route(g, -480, -300, -300, -120)
    assert(r, "負座標：十字連通")
    assert(r.len > 330 and r.len < 390, "負座標：長度合理，實得 " .. tostring(r.len))
end
--------------------------------------------------------------------------------
-- 十六、路寬容差（MP 實測根因回歸，codex 定位）：streets.xml 是道路中心線，
-- 寬路支路端點停在路緣——白鴿街(w8)端點 (12936,3528) 距麻雀街(w6)中心線
-- y=3531 有 3 格，固定 1.5 容差接不上（整個住宅區懸空 noroad）；容差改
-- 兩路半寬和（4+3+0.5=7.5）後必須連通。fixture 帶 width＝守住抽取→builder
-- 的 width 傳遞鏈（width 欄位缺失時整套退化成固定 5.5 的死碼）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Sparrow St", src = "M", width = 6, pts = { 12800, 3531, 13000, 3531 } },
        { name = "Dove St", src = "M", width = 8, pts = { 12936, 3528, 12936, 3400 } },
    }, nil)
    local r = route(g, 12820, 3531, 12936, 3420)
    assert(r, "路寬容差：w8 支路端點距 w6 幹道 3 格仍連通")
    assert(r.len > 215 and r.len < 240, "路寬容差：長度 ≈227，實得 " .. tostring(r.len))
    -- 對照：無 width（預設半寬 2.5+2.5+0.5=5.5）在 3 格斷口也該連——驗證
    -- 預設值不比舊 1.5 更嚴
    local g2 = buildAll({
        { name = "A", src = "M", pts = { 0, 0, 200, 0 } },
        { name = "B", src = "M", pts = { 100, 4, 100, 80 } }, -- 端點距中心線 4 格
    }, nil)
    assert(route(g2, 10, 0, 100, 70), "路寬容差：預設半寬涵蓋 4 格斷口")
end

--------------------------------------------------------------------------------
-- 十七、雙線公路互通（MP 實測繞遠根因之二回歸）：vanilla 分隔帶公路畫成兩條
-- 平行 polyline（實測中央帶 10 格），支路端點只畫到近側線——路口間隙容差
-- （ATTACH_SLACK=4.5）必須讓「南線、北線、支路」三方在路口互通，否則 A* 沿
-- 南線繞到遠端迴轉頭折返（離線 repro ratio 8.94 → 修後 1.15）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "HwyS", src = "M", width = 6, pts = { 12200, 3455, 12960, 3455 } },
        { name = "HwyN", src = "M", width = 6, pts = { 12200, 3445, 12960, 3445 } },
        { name = "Feeder", src = "M", width = 6, pts = { 12932, 3531, 12932, 3455 } }, -- 停南線
        { name = "Artery", src = "M", width = 8, pts = { 12936, 3442, 12936, 3000 } }, -- 幹道接北線端
    }, nil)
    local r = route(g, 12932, 3520, 12936, 3050)
    assert(r, "雙線公路：支路→南線→北線→幹道連通")
    local straight = math.sqrt((12936 - 12932) ^ 2 + (3050 - 3520) ^ 2)
    assert(r.len < straight * 1.3, "雙線公路：不繞行（len=" .. tostring(r.len) .. "）")
end

--------------------------------------------------------------------------------
-- 十七之二、端點被橫向吸附時保留原線（AutoDrive 1002x）：吸附把路段端點／折線頂點
-- 橫向拖走，整段會被拉斜——Station Link Road 南端併到 4.5 格外的路口點，109 格斜到
-- 路面邊緣；KY-841 南線頂點被拖到北線成 V 形。現在原端點留在原線上，另接一條短接線
-- 到吸附點：直行沿原線，連通照舊。
--------------------------------------------------------------------------------
do
    -- 沿路線折線在 y＝某值處內插 x（路線須單調南行或北行）
    local function xAtY(r, y)
        for i = 1, #r.pts - 3, 2 do
            local ax, ay, bx, by = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
            if (ay - y) * (by - y) <= 0 and ay ~= by then
                return ax + (bx - ax) * (y - ay) / (by - ay)
            end
        end
    end
    -- 錯位接續：Link 南端 (100,111) 與 First 起點 (95.5,111) 端點對端點合流
    local g = buildAll({
        { name = "Link", src = "M", width = 7, pts = { 100, 0, 100, 111 } },
        { name = "First", src = "M", width = 14, pts = { 95.5, 111, 95.5, 400 } },
    }, nil)
    local r = route(g, 100, 10, 95.5, 390)
    assert(r, "錯位接續：連通")
    for _, y in ipairs({ 20, 60, 100, 105 }) do
        assert(math.abs(xAtY(r, y) - 100) < 0.01, ("錯位接續：Link 在 y=%d 仍在原線 x=100，實得 %s"):format(y, tostring(xAtY(r, y))))
    end
    for _, y in ipairs({ 117, 200, 380 }) do
        assert(math.abs(xAtY(r, y) - 95.5) < 0.01, ("錯位接續：First 在 y=%d 仍在原線 x=95.5，實得 %s"):format(y, tostring(xAtY(r, y))))
    end
    assert(r.len > 384 and r.len < 386, "錯位接續：長度 ≈ 101＋4.5＋279，實得 " .. tostring(r.len))
    -- 雙線公路頂點：南線內部頂點 (150,10) 投影到北線 (150,0) 成 T 字
    g = buildAll({
        { name = "HwyN", src = "M", width = 6, pts = { 0, 0, 300, 0 } },
        { name = "HwyS", src = "M", width = 6, pts = { 0, 10, 150, 10, 300, 10 } },
    }, nil)
    r = route(g, 5, 10, 295, 10)
    assert(r and math.abs(r.len - 290) < 0.01, "雙線頂點：南線直行 290，實得 " .. tostring(r and r.len))
    for i = 2, #r.pts, 2 do
        assert(math.abs(r.pts[i] - 10) < 0.01, "雙線頂點：南線直行不經北線（不再是 V 形），y=" .. r.pts[i])
    end
    r = route(g, 5, 10, 295, 0)
    assert(r and r.len < 320, "雙線頂點：兩線仍由短接線互通，實得 " .. tostring(r and r.len))
    -- 小幅錯位（3 格 ≤ 路的半寬 5）：拉斜後的線仍在路面內，照舊合流成一點，不多一個折點——
    -- 兩條街各自被併到偏出去的路口點時，保留原端點反而會在路口畫出折去再折回的尖角。
    g = buildAll({
        { name = "LinkW", src = "M", width = 10, pts = { 100, 0, 100, 111 } },
        { name = "FirstW", src = "M", width = 10, pts = { 97, 111, 97, 400 } },
    }, nil)
    r = route(g, 100, 10, 97, 390)
    assert(r, "小幅錯位：連通")
    local ends = 0
    for i = 1, #r.pts, 2 do
        if r.pts[i + 1] == 111 and (r.pts[i] == 100 or r.pts[i] == 97) then ends = ends + 1 end
    end
    assert(ends == 1, "小幅錯位：只經過一個合流點，不保留兩個原端點；實得 " .. ends)
    -- 橫拖恰等於半寬（AutoDrive 玩家回報 Rosewood Road）：轉角頂點被併到 4 格外、同在東西線上的
    -- 支路端點，w8 拖 4.0＝半寬；舊判定（嚴格大於）不保留，整段 200 格斜到路緣。兩種折線方向各
    -- 守 markKeep 的起點／終點判定：正向轉角是南北段的終點，反向是起點。
    for _, rosePts in ipairs({ { 100, 0, 100, 200, 160, 200 }, { 160, 200, 100, 200, 100, 0 } }) do
        local label = rosePts[1] == 100 and "恰等於半寬（終點）" or "恰等於半寬（起點）"
        g = buildAll({
            { name = "Rose", src = "M", width = 8, pts = rosePts },
            { name = "Angel", src = "M", width = 8, pts = { 0, 200, 96, 200 } },
        }, nil)
        r = route(g, 100, 10, 150, 200)
        assert(r, label .. "：連通")
        for _, y in ipairs({ 20, 100, 180, 195 }) do
            assert(math.abs(xAtY(r, y) - 100) < 0.01,
                ("%s：南北段在 y=%d 仍在原線 x=100，實得 %s"):format(label, y, tostring(xAtY(r, y))))
        end
        r = route(g, 10, 200, 100, 10)
        assert(r and math.abs(r.len - 280) < 0.01, label .. "：支路照舊接上轉角（86＋4＋190），實得 " .. tostring(r and r.len))
    end
end

--------------------------------------------------------------------------------
-- 十八、深野外 nearestSnap fallback（2026-08-20 軍事基地實測回歸）：目標離
-- 路網超過 SNAP_RING 上限 160 格→ring 全空，須改導到「路網最近點」而非整條
-- noroad（實案：Muldraugh(12895,3498)→基地(5783,12484) 終點離最近路 >160）。
-- 起點側同理；graph 空仍回 nil（繪製端另有直線 fallback）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Lone Rd", src = "M", width = 6, pts = { 0, 0, 400, 0 } },
    }, nil)
    -- 終點在路網外 500 格（>160 上限）
    local r = route(g, 10, 0, 200, 500)
    assert(r, "深野外終點：nearestSnap 須回路線")
    assert(math.abs(r.ex - 200) < 1 and math.abs(r.ey) < 1,
        "深野外終點：路線終錨＝路網最近投影點 (200,0)，實得 ("
        .. tostring(r.ex) .. "," .. tostring(r.ey) .. ")")
    -- 起點也在路網外：雙向 fallback
    local r2 = route(g, 200, -300, 380, 900)
    assert(r2, "深野外起訖：雙向 nearestSnap 須回路線")
    -- graph 空＝真 noroad 仍 nil
    local g0 = buildAll({}, nil)
    assert(route(g0, 0, 0, 10, 10) == nil, "空 graph 仍回 nil（繪製端直線 fallback 接手）")
end

-- 十八之二、nearestSnap 粗格擴圈＝逐段全掃（超大世界：Real USA 9.6 萬段，離路 20 公里每次全掃 0.3 秒）：
-- 三團街道散在 6 萬格內，隨機點（含離路上萬格、團與團之間、世界外側）的最近投影與距離
-- 必須跟逐段全掃一致；同距離取段號小者（上下對稱兩條路的正中間）。
do
    local seed = 4242
    local function rnd(n) seed = (seed * 16807) % 2147483647; return seed % n end
    local streets = {}
    for _, c in ipairs({ { 1000, 1000 }, { 40000, 9000 }, { 22000, 60000 } }) do
        for i = 1, 40 do
            local x, y = c[1] + rnd(3000), c[2] + rnd(3000)
            streets[#streets + 1] = { name = "R" .. #streets, src = "M", width = 6,
                pts = { x, y, x + rnd(400) - 200, y + rnd(400) - 200 } }
        end
    end
    streets[#streets + 1] = { name = "TieN", src = "M", width = 6, pts = { 70000, 30000, 71000, 30000 } }
    streets[#streets + 1] = { name = "TieS", src = "M", width = 6, pts = { 70000, 32000, 71000, 32000 } }
    local g = buildAll(streets, nil)
    local function brute(x, y)
        local best, bx, by = math.huge, nil, nil
        for s = 1, g.segCount do
            local ax, ay, ex, ey = g.sx1[s], g.sy1[s], g.sx2[s], g.sy2[s]
            local dx, dy = ex - ax, ey - ay
            local l2 = dx * dx + dy * dy
            local t = l2 > 0 and ((x - ax) * dx + (y - ay) * dy) / l2 or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local qx, qy = ax + t * dx, ay + t * dy
            local d2 = (x - qx) * (x - qx) + (y - qy) * (y - qy)
            if d2 < best then best, bx, by = d2, qx, qy end
        end
        return math.sqrt(best), bx, by
    end
    local probes = { { 70500, 31000 }, { -20000, -20000 }, { 250000, 250000 }, { 20000, 30000 } }
    for _ = 1, 200 do probes[#probes + 1] = { rnd(90000) - 10000, rnd(90000) - 10000 } end
    for _, p in ipairs(probes) do
        local hit = mod.nearestRoad(g, 0, p[1], p[2], math.huge)
        local d, qx, qy = brute(p[1], p[2])
        assert(hit and math.abs(hit.dist - d) < 1e-6 and math.abs(hit.x - qx) < 1e-6 and math.abs(hit.y - qy) < 1e-6,
            "十八之二：nearestSnap 須等於逐段全掃 @" .. p[1] .. "," .. p[2] .. " 得 "
            .. tostring(hit and hit.dist) .. " 應 " .. d)
    end
    local tie = mod.nearestRoad(g, 0, 70500, 31000, math.huge)
    assert(tie.name == "TieN", "十八之二：同距離取段號小者（先建的 TieN），實得 " .. tostring(tie.name))
    -- 路很少、範圍很大（兩條相隔約 40 萬格的路）：粗格掃到超過段數就改全掃，不能把查詢預算耗在空格上
    local sparse = buildAll({
        { name = "FarA", src = "M", width = 6, pts = { -32768, -32768, -32760, -32768 } },
        { name = "FarB", src = "M", width = 6, pts = { 262135, 262143, 262143, 262143 } },
    }, nil)
    local hit = mod.nearestRoad(sparse, 0, 100000, 100000, math.huge)
    assert(hit and hit.name == "FarA", "十八之二：稀疏大範圍仍找得到最近的路，實得 " .. tostring(hit and hit.name))
    local far, ferr = mod.findRoute(sparse, 150000, 262000, 262140, 262143)
    assert(far and not ferr and math.abs(far.sy - 262143) < 1e-6,
        "十八之二：起點離路 11 萬格也接到最近的 FarB 算出路線")
end

--------------------------------------------------------------------------------
-- 十九、雙線公路 Z 字＝已知行為（斷口橋接已撤回 2026-08-20——「端點對齊＋
-- 距離」合成路會把排屋後巷/圍籬/河岸誤接成可走，導錯路實害 > Z 字視覺瑕疵。
-- 本案例鎖「不橋接」的真實拓撲：縱街被雙線帶切開時，路線借遠處貫穿點過帶
-- ＝合法繞行；嚴謹橋接需驗證「兩端切線同軸＋縫隙內確有橫穿道路」才可重做）
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "N Street", src = "M", width = 6, pts = { 12513, 3000, 12513, 3442 } },
        { name = "HwyN", src = "M", width = 6, pts = { 12224, 3445, 12932, 3445 } },
        { name = "HwyS", src = "M", width = 6, pts = { 12224, 3455, 12932, 3455 } },
        { name = "S Street", src = "M", width = 6, pts = { 12513, 3458, 12513, 3899 } },
        -- 遠處貫穿點（過帶唯一通道；縱街端點距公路 3 格由 attach 半寬和接上）
        { name = "Cross", src = "M", width = 6, pts = { 12900, 3400, 12900, 3500 } },
    }, nil)
    local r = route(g, 12513, 3050, 12513, 3850)
    assert(r, "雙線帶：縱街經貫穿點連通（attach 接上兩線）")
    -- 不橋接＝允許繞行（借 12900 貫穿點）；上限鎖「有連通」而非「直穿」
    assert(r.len > (3850 - 3050), "雙線帶：繞行長度必大於直線（未憑空造路）")
end

--------------------------------------------------------------------------------
-- 二十、折線繪製段級剔除（2026-08-20 拖動路線消失回歸）：舊點級哨兵把
-- 「前一節離屏、後一節穿窗」的線段誤砍。抽 drawRoutePolyline 原始碼＋stub
-- （正交恆等投影：世界＝UI 座標），斷言穿窗長段必畫
--------------------------------------------------------------------------------
do
    local drawBody = source:match("(local projX, projY = {}, {}.-\nend)\n\nlocal function drawApproach")
    assert(drawBody, "找不到 drawRoutePolyline 區段（結構變了？同步更新錨點）")
    local lines = {}
    local prelude = [[
local sqrt = math.sqrt
local floor = math.floor
local function dist2(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    return dx * dx + dy * dy
end
local ROUTE_UNDER = { w = 3, a = 0.5, r = 0, g = 0, b = 0 }
local ROUTE_OVER = { w = 1, a = 0.9, r = 0, g = 1, b = 1 }
local function logf() end
local Core = {
    visibleWorldAABB = function(inner) return 0, inner.width, 0, inner.height end,
    clipSegment = nil,
}
]]
    local chunk = assert((loadstring or load)(prelude .. drawBody ..
        "\nreturn drawRoutePolyline", "route-draw"))
    local drawRoutePolyline = chunk()
    local inner = {
        width = 100, height = 100,
        drawLine = function(self, _, x1, y1, x2, y2) lines[#lines + 1] = { x1, y1, x2, y2 } end,
    }
    local mapAPI = {
        worldToUIX = function(_, x, y) return x end,
        worldToUIY = function(_, x, y) return y end,
        uiToWorldX = function(_, x, y) return x end,
        uiToWorldY = function(_, x, y) return y end,
    }
    -- 縱線三頂點：起點與第二點都在窗外上方，第二→第三節縱貫視窗（0..100）
    local route = { pts = { 50, -1000, 50, -500, 50, 1500 } }
    drawRoutePolyline(inner, route, mapAPI, 1, 50, -1000)
    local crossing = false
    for i = 1, #lines do
        local l = lines[i]
        if l[1] == 50 and l[3] == 50 and math.min(l[2], l[4]) <= 0
            and math.max(l[2], l[4]) >= 100 then
            crossing = true
        end
    end
    assert(crossing, "段級剔除：前節離屏、後節穿窗的線段必畫（舊點級哨兵誤砍）")
    -- 全離屏路線：零繪製（剔除仍生效）
    lines = {}
    local route2 = { pts = { 500, 500, 500, 900, 500, 1500 } }
    drawRoutePolyline(inner, route2, mapAPI, 1, 500, 500)
    assert(#lines == 0, "段級剔除：全離屏路線零繪製（實得 " .. #lines .. " 條）")
end

--------------------------------------------------------------------------------
-- 十四、避讓圈 detour（nav API v3：blocked 改道）——回字形雙路：直路 vs 繞路，
-- 堵點蓋直路中段 → 繞路勝出；無堵點 → 直路。目標貼堵點（軟封鎖仍可達）。
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Straight", src = "M", pts = { 0, 0, 200, 0 } },
        { name = "DetourW", src = "M", pts = { 0, 0, 0, 60 } },
        { name = "DetourN", src = "M", pts = { 0, 60, 200, 60 } },
        { name = "DetourE", src = "M", pts = { 200, 60, 200, 0 } },
    }, nil)
    local edgeBase = g.edgeCount
    -- 無避讓：直路 ≈190
    local r0 = mod.findRoute(g, 5, 0, 195, 0)
    assert(r0, "避讓：基準路線存在")
    assert(r0.len < 250, "避讓：無堵點走直路（len ≈190，實得 " .. tostring(r0.len) .. "）")
    -- 堵點在直路中段 (100,0) r=12：繞北環 ≈310（190+120），必須勝過吃罰的直路
    local r1 = mod.findRoute(g, 5, 0, 195, 0, 100, 0, 12)
    assert(r1, "避讓：detour 路線存在")
    assert(r1.len > 250 and r1.len < 400,
        "避讓：堵點蓋直路 → 繞北環（len ≈310，實得 " .. tostring(r1.len) .. "）")
    assertRouteMetadata(r1, "避讓 detour")
    assert(r1.avoidPenalty == 0, "避讓：繞路本體不應帶 avoidPenalty")
    assert(g.adjTo[edgeBase + 1] == nil and g.adjLen[edgeBase + 1] == nil
        and g.adjNext[edgeBase + 1] == nil and g.adjSurface[edgeBase + 1] == nil
        and g.adjWidth[edgeBase + 1] == nil, "避讓：temporary edge 全 SoA 回滾")
    assert(g.nx[g.nodeCount + 1] == nil and g.adjHead[g.nodeCount + 1] == nil,
        "避讓：temporary node 回滾")
    -- 目標貼堵點：軟封鎖不是硬移除，仍要給路（吃罰照走）
    local r2 = mod.findRoute(g, 5, 0, 102, 0, 100, 0, 12)
    assert(r2, "避讓：目標在堵點圈內仍可達（軟封鎖）")
    assertRouteMetadata(r2, "避讓堵點內目標")
    assert(r2.avoidPenalty >= 0, "避讓：堵點懲罰欄位保持獨立")
end

-- 同一長段 direct 被 avoid 命中時仍須跑 graph A*；替代路中段離 direct 200 格，
-- 超出 SNAP_RING，舊版只看同段 shortcut 會漏掉。
do
    local g = buildAll({
        { name = "Direct", src = "M", width = 6, segSurface = { "paved" },
            pts = { 0, 0, 1000, 0 } },
        { name = "W", src = "M", width = 6, segSurface = { "paved" },
            pts = { 0, 0, 0, 200 } },
        { name = "N", src = "M", width = 6, segSurface = { "paved" },
            pts = { 0, 200, 1000, 200 } },
        { name = "E", src = "M", width = 6, segSurface = { "paved" },
            pts = { 1000, 200, 1000, 0 } },
    }, nil)
    local r = mod.findRoute(g, 400, 0, 600, 0, 500, 0, 20)
    assertRouteMetadata(r, "同段 avoid 遠端繞路")
    assert(r.avoidPenalty == 0 and r.len > 2100,
        "同段 avoid：runAStar 找到 SNAP_RING 外的合法遠端繞路")
end

-- 多避讓圈（nav API v9 requestDetour 第 7 參）：直路被主圈 A 堵、北環被附加圈 B 堵 → 走南環；只給主圈＝北環
-- （AutoDrive E2E dixie9050w：第二次改道只避新堵點，A* 原路繞回第一次的堵點）。三條都被圈住＝軟封鎖照樣給路。
do
    local g = buildAll({
        { name = "Straight", src = "M", pts = { 0, 0, 200, 0 } },
        { name = "NorthW", src = "M", pts = { 0, 0, 0, 60 } },
        { name = "NorthN", src = "M", pts = { 0, 60, 200, 60 } },
        { name = "NorthE", src = "M", pts = { 200, 60, 200, 0 } },
        { name = "SouthW", src = "M", pts = { 0, 0, 0, -150 } },
        { name = "SouthS", src = "M", pts = { 0, -150, 200, -150 } },
        { name = "SouthE", src = "M", pts = { 200, -150, 200, 0 } },
    }, nil)
    local north = mod.findRoute(g, 5, 0, 195, 0, 100, 0, 12)
    assert(north and north.avoidPenalty == 0 and north.len > 250 and north.len < 400,
        "多避讓圈：只避直路 → 北環（len ≈310，實得 " .. tostring(north and north.len) .. "）")
    local south = mod.findRoute(g, 5, 0, 195, 0, 100, 0, 12, nil, { 100, 60, 12 })
    assertRouteMetadata(south, "多避讓圈南環")
    assert(south.avoidPenalty == 0 and south.len > 450 and south.len < 600,
        "多避讓圈：直路與北環都堵 → 南環（len ≈510，實得 " .. tostring(south.len) .. "）")
    local all = mod.findRoute(g, 5, 0, 195, 0, 100, 0, 12, nil, { 100, 60, 12, 100, -150, 12 })
    assert(all and all.avoidPenalty > 0, "多避讓圈：三條都堵仍給路（軟封鎖），avoidPenalty>0 標出穿圈")
end

--------------------------------------------------------------------------------
-- 二十一、RoadPatch fingerprint：街名翻譯不影響、其他 src/map MOD 不影響；
-- targetSrc 的 geometry 或 width 任一不符則原子 fail closed。
--------------------------------------------------------------------------------
do
    local official = {
        { name = "Oak Street", src = "M", width = 6, pts = { 0, 0, 10, 0, 20, 0 } },
    }
    local patch = patchFor(official, "M", "fingerprint")
    local translated = {
        { name = "橡樹街", src = "M", width = 6, pts = { 0, 0, 10, 0, 20, 0 } },
        { name = "Mod Road", src = "OtherMap", width = 17, pts = { 900, 900, 950, 950 } },
    }
    local ok, state = mod.applyRoadPatches(translated, patch)
    assert(ok and state == "applied", "RoadPatch fingerprint：翻譯名＋其他 src 仍命中")
    assert(#translated == 2, "RoadPatch fingerprint：其他 map street 原樣留在同一 patched 表")

    -- 合併後的 nil 來源不再作為補丁證據；完整容器認證由 production 抽取器處理。
    local failOpen = {
        { name = "橡樹街", src = nil, width = 6, pts = { 0, 0, 10, 0, 20, 0 } },
        { name = "濱河路", src = nil, width = 9, pts = { 500, 500, 560, 500 } },
    }
    ok, state = mod.applyRoadPatches(failOpen, patch)
    assert(not ok and failOpen._roadPatchTag == nil, "未認證來源不得靠幾何聯集套補丁")
    assert(failOpen[1].segSurface == nil and failOpen[2].segWidth == nil,
        "拒套時不得部分修改未認證來源")

    local failOpenMissing = {
        { name = "濱河路", src = nil, width = 9, pts = { 500, 500, 560, 500 } },
    }
    ok, state = mod.applyRoadPatches(failOpenMissing, patch)
    assert(not ok and failOpenMissing._roadPatchTag == nil,
        "官方來源缺席時拒套，保留原始資料")

    local mismatch = {
        { name = "Oak Street", src = "M", width = 7, pts = { 0, 0, 10, 0, 20, 0 } },
    }
    local original = mismatch[1]
    ok, state = mod.applyRoadPatches(mismatch, patch)
    assert(not ok and state == "fingerprint mismatch", "RoadPatch fingerprint：width mismatch 拒套")
    assert(mismatch[1] == original and mismatch._roadPatchTag == nil,
        "RoadPatch fingerprint：mismatch 不得部分改寫 ex.out")
    local unicode = {
        { name = "譯名", src = "地圖", width = 6, pts = { 0, 0, 20, 0 } },
    }
    local unicodePatch = patchFor(unicode, "地圖", "unicode")
    ok, state = mod.applyRoadPatches(unicode, unicodePatch)
    assert(ok and state == "applied", "RoadPatch compact identity：非 ASCII src 不依字串長度")

    local hugePts = {}
    for i = 1, 10000 do
        hugePts[i * 2 - 1], hugePts[i * 2] = i, 0
    end
    local abusive = {
        { name = "Oak", src = "M", width = 6, pts = { 0, 0, 10, 0, 20, 0 } },
        { name = "DoS", src = "OtherMap", width = 6, pts = hugePts },
    }
    ok, state = mod.applyRoadPatches(abusive, patch)
    assert(ok and state == "applied" and abusive[2].segSurface == nil
        and abusive[2].segWidth == nil and abusive[2].segRemoved == nil,
        "RoadPatch limits：大量 non-target 不clone、不建 metadata/ID")
end

--------------------------------------------------------------------------------
-- 二十二、RoadPatch clean apply order／idempotence／searchable：remove →
-- width/surface overrides → add → bridge；searchable 必須明示 boolean。
--------------------------------------------------------------------------------
do
    local streets = {
        { name = "Base", src = "M", width = 6, pts = { 0, 0, 10, 0, 20, 0 } },
    }
    local patch = patchFor(streets, "M", "ordered")
    local compact = patch.geometrySet[mod.fingerprintKey(streets[1])]
    local id0 = mod.segmentId(compact, 0)
    local id1 = mod.segmentId(compact, 1)
    patch.removeCount, patch.remove = 1, { id0 }
    patch.addCount, patch.add = 1, {
        { id = "candidate:add", src = "M", width = 4, surface = "gravel",
            searchable = false, pts = { 30, 0, 40, 0 } },
    }
    patch.bridgeCount, patch.bridge = 1, {
        { id = "candidate:bridge", src = "M", width = 5, surface = "paved",
            searchable = true, name = "Approved Bridge", pts = { 40, 0, 50, 0 } },
    }
    patch.widthCount, patch.width = 1, { { id = id1, value = 3 } }
    patch.surfaceCount, patch.surface = 2, {
        { id = id0, value = "paved" },
        { id = id1, value = "dirt" },
    }
    local ok, state = mod.applyRoadPatches(streets, patch)
    assert(ok and state == "applied" and #streets == 3, "RoadPatch apply：全操作一次套用")
    assert(streets[1].segRemoved[1] == true, "RoadPatch apply：remove 先標記")
    assert(streets[1].segWidth[2] == 3 and streets[1].segSurface[2] == "dirt",
        "RoadPatch apply：width/surface 覆寫正確 segment")
    assert(streets[2].searchable == false and not mod.streetSearchable(streets[2]),
        "RoadPatch apply：add 明示 searchable=false")
    assert(streets[3].searchable == true and mod.streetSearchable(streets[3]),
        "RoadPatch apply：明示 searchable bridge 可進 index")
    assert(mod.streetSearchable(streets[1]), "RoadPatch apply：只 remove 一段的原街仍可搜尋")
    local patchedGraph = buildAll(streets, nil)
    local indexStreet = {
        name = "Winner", src = "A", width = 6,
        pts = { 0, 10, 300, 10, 900, 10 }, segRemoved = { true, false },
    }
    local ax, ay = mod.streetIndexAnchor(indexStreet, function(cx)
        if cx == 1 then return "B" end
        return "A"
    end, {})
    -- seg1 被 removed；seg2 前半落在敗者街道格 1，錨點取街道格 2 的起點 600
    -- （按 256 格切會誤錨在 512）
    assert(ax == 600 and ay == 10,
        "street index：跳過 removed／敗者街道格，錨定首個實際保留子段")
    assert(route(patchedGraph, 31, 0, 49, 0),
        "RoadPatch apply：non-searchable add 仍進同一 patched graph")
    local addIdentity = streets[2]
    ok, state = mod.applyRoadPatches(streets, patch)
    assert(ok and state == "already" and #streets == 3 and streets[2] == addIdentity,
        "RoadPatch apply：相同 tag idempotent、不重複 append")
    local other = patchFor(streets, "M", "different")
    ok, state = mod.applyRoadPatches(streets, other)
    assert(not ok and state == "different patch already applied",
        "RoadPatch apply：不同 patch 不可疊套")
end

--------------------------------------------------------------------------------
-- 二十三、RoadPatch conflict 原子性：同 segment 重複 surface 即整份拒絕；
-- staged clone 不得洩漏到原 ex.out。
--------------------------------------------------------------------------------
do
    local streets = {
        { name = "Base", src = "M", width = 6, pts = { 0, 0, 20, 0 } },
    }
    local original = streets[1]
    local patch = patchFor(streets, "M", "conflict")
    local id = mod.segmentId(patch.geometrySet[mod.fingerprintKey(streets[1])], 0)
    patch.surfaceCount, patch.surface = 2, {
        { id = id, value = "paved" },
        { id = id, value = "dirt" },
    }
    local ok, state = mod.applyRoadPatches(streets, patch)
    assert(not ok and state == "surface conflict", "RoadPatch conflict：重複 metadata fail closed")
    assert(streets[1] == original and original.segSurface == nil
        and streets._roadPatchTag == nil, "RoadPatch conflict：原表零部分 mutation")
    local countMismatch = patchFor(streets, "M", "count-mismatch")
    countMismatch.surfaceCount = 0
    countMismatch.surface = { { id = id, value = "paved" } }
    ok, state = mod.applyRoadPatches(streets, countMismatch)
    assert(not ok and state == "patch count/array mismatch"
        and streets[1] == original and streets._roadPatchTag == nil,
        "RoadPatch preflight：count 與 dense array 必須 exact 一致")
    local widthMismatch = patchFor(streets, "M", "width-limit")
    widthMismatch.widthCount = 1
    widthMismatch.width = { { id = id, value = 65 } }
    ok, state = mod.applyRoadPatches(streets, widthMismatch)
    assert(not ok and state == "width conflict", "RoadPatch width：超過 1..64 fail closed")
    local missingSearchable = patchFor(streets, "M", "searchable-required")
    missingSearchable.addCount = 1
    missingSearchable.add = {
        { id = "missing", src = "M", width = 4, surface = "paved", pts = { 30, 0, 40, 0 } },
    }
    ok, state = mod.applyRoadPatches(streets, missingSearchable)
    assert(not ok and state == "invalid add/bridge searchable",
        "RoadPatch add：searchable 缺欄 fail closed")
    local longName = patchFor(streets, "M", "name-limit")
    longName.addCount = 1
    longName.add = {
        { id = "long", src = "M", width = 4, surface = "paved",
            searchable = false, name = string.rep("x", 1025), pts = { 30, 0, 40, 0 } },
    }
    ok, state = mod.applyRoadPatches(streets, longName)
    assert(not ok and state == "invalid add/bridge name",
        "RoadPatch add：超長名稱不保留 search copy")
end

--------------------------------------------------------------------------------
-- 二十四、parallel metadata SoA：gate/cut/snap/adj 全程保存；重複 edge metadata
-- 衝突採 unknown/min width，route arrays 與 pts 段數嚴格對齊。
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Wide Paved", src = "M", width = 8, segSurface = { "paved" },
            pts = { 0, 0, 100, 0 } },
        { name = "Narrow Dirt Duplicate", src = "M", width = 4, segSurface = { "dirt" },
            pts = { 0, 0, 100, 0 } },
    }, nil)
    assert(g.segCount == 1, "metadata duplicate：snap segment 去重")
    assert(g.sSurface[1] == "unknown" and g.sWidth[1] == 4,
        "metadata duplicate：snap 採 unknown/min width")
    for e = 1, g.edgeCount do
        assert(g.adjSurface[e] == "unknown" and g.adjWidth[e] == 4,
            "metadata duplicate：adj 採 unknown/min width")
    end
    local r = route(g, 0, 0, 100, 0)
    assertRouteMetadata(r, "metadata duplicate route")
    assert(r.segSurface[1] == "unknown" and r.segWidth[1] == 4,
        "metadata duplicate：route 保存保守 metadata")
    local mixed = buildAll({
        { name = "P", src = "M", width = 8, segSurface = { "paved" },
            pts = { 0, 20, 100, 20 } },
        { name = "G", src = "M", width = 5, segSurface = { "gravel" },
            pts = { 100, 20, 200, 20 } },
    }, nil)
    local mixedRoute = route(mixed, 0, 20, 200, 20)
    assertRouteMetadata(mixedRoute, "metadata fromEdge route")
    local sawPaved, sawGravel = false, false
    for i = 1, #mixedRoute.segSurface do
        if mixedRoute.segSurface[i] == "paved" then sawPaved = true end
        if mixedRoute.segSurface[i] == "gravel" then sawGravel = true end
    end
    assert(sawPaved and sawGravel, "metadata fromEdge：回溯保存每條 edge 的不同 surface")
end

--------------------------------------------------------------------------------
-- 二十五、保守 surface cost：108 格 paved 可勝 100 格 dirt；dirt-only 仍可達；
-- width 僅 metadata、不影響 MiniMap 全域 A*；approach 不塞入 pts。
--------------------------------------------------------------------------------
do
    assert(math.abs(mod.edgeTravelCost(100, "paved", 2) - 100) < 1e-9
        and math.abs(mod.edgeTravelCost(100, "unknown", 8) - 100) < 1e-9
        and math.abs(mod.edgeTravelCost(100, "gravel", 2) - 105) < 1e-9
        and math.abs(mod.edgeTravelCost(100, "dirt", 8) - 110) < 1e-9,
        "surface cost：倍率固定 1.00/1.00/1.05/1.10，width 不參與")
    local g = buildAll({
        { name = "Dirt Direct", src = "M", width = 6, segSurface = { "dirt" },
            pts = { 0, 0, 100, 0 } },
        { name = "Paved W", src = "M", width = 2, segSurface = { "paved" },
            pts = { 0, 0, 0, 4 } },
        { name = "Paved N", src = "M", width = 2, segSurface = { "paved" },
            pts = { 0, 4, 100, 4 } },
        { name = "Paved E", src = "M", width = 2, segSurface = { "paved" },
            pts = { 100, 4, 100, 0 } },
    }, nil)
    local r = route(g, 0, 0, 100, 0)
    assertRouteMetadata(r, "paved alternative")
    assert(r.len > 107 and r.len < 109, "surface cost：選 108 格 paved 而非 100 格 dirt")
    for i = 1, #r.segSurface do
        assert(r.segSurface[i] == "paved", "surface cost：替代路逐段皆 paved")
    end
    assert(math.abs(r.cost - r.len) < 1e-6 and r.avoidPenalty == 0,
        "surface cost：paved cost 與幾何 len 分離但數值相等")

    local dirtGraph = buildAll({
        { name = "Only Dirt", src = "M", width = 3, segSurface = { "dirt" },
            pts = { 0, 0, 100, 0 } },
    }, nil)
    local dirt = route(dirtGraph, -10, 10, 110, 20)
    assertRouteMetadata(dirt, "dirt-only")
    assert(dirt.cost > dirt.len and dirt.segSurface[1] == "dirt",
        "surface cost：dirt 有界加權但仍可達")
    assert(dirt.pts[1] ~= -10 and dirt.pts[#dirt.pts - 1] ~= 110,
        "approach：玩家→起錨／終錨→目標不進 pts")
    local blocked = mod.findRoute(dirtGraph, 0, 0, 100, 0, 50, 0, 5)
    assertRouteMetadata(blocked, "dirt-only unavoidable detour")

    assert(blocked.avoidPenalty == 100000,
        "surface cost：單一路徑不可避時 avoidPenalty 獨立標記")
end

--------------------------------------------------------------------------------
-- 二十五之二、RoadPatch bridge 多算一成（2026-10-20 使用者裁定 R6）：差距不到一成走官方街、
-- 超過一成仍走 bridge（不刪路）；同一條邊也是官方街＝照官方算；起終點落在 bridge 上也加權。
--------------------------------------------------------------------------------
do
    assert(math.abs(mod.edgeTravelCost(100, "paved", 7, true) - 110) < 1e-9
        and math.abs(mod.edgeTravelCost(100, "dirt", 7, true) - 121) < 1e-9
        and math.abs(mod.edgeTravelCost(100, "paved", 7, nil) - 100) < 1e-9,
        "bridge cost：surface 倍率之上再乘 1.10")
    local function detourVsBridge(side)
        return buildAll({
            { name = "", src = "M", width = 7, segSurface = { "paved" }, bridge = true,
                pts = { 0, 0, 100, 0 } },
            { name = "Official", src = "M", width = 6, segSurface = { "paved", "paved", "paved" },
                pts = { 0, 0, 0, side, 100, side, 100, 0 } },
        }, nil)
    end
    local near = route(detourVsBridge(4), 0, 0, 100, 0)
    assertRouteMetadata(near, "bridge 差 8%")
    assert(near.len > 107 and near.len < 109 and math.abs(near.cost - near.len) < 1e-6,
        "bridge cost：官方街只長 8%（< 一成）時走官方街，實得 len " .. near.len)
    local far = route(detourVsBridge(10), 0, 0, 100, 0)
    assertRouteMetadata(far, "bridge 差 20%")
    assert(math.abs(far.len - 100) < 1e-6 and math.abs(far.cost - 110) < 1e-6,
        "bridge cost：官方街長 20% 時仍走 bridge（不刪路），cost＝len×1.10，實得 len " .. far.len)
    -- 同幾何的 bridge 與官方街合成一條邊／snap 段：照官方算（不因多一個 bridge 貢獻者變貴）；
    -- 兩端各接官方短街，A* 展開經過合成邊（同段直達只看 snap 段）。
    local dupGraph = buildAll({
        { name = "", src = "M", width = 7, segSurface = { "paved" }, bridge = true, pts = { 0, 0, 100, 0 } },
        { name = "Official", src = "M", width = 7, segSurface = { "paved" }, pts = { 0, 0, 100, 0 } },
        { name = "West", src = "M", width = 7, segSurface = { "paved" }, pts = { -50, 0, 0, 0 } },
        { name = "East", src = "M", width = 7, segSurface = { "paved" }, pts = { 100, 0, 150, 0 } },
    }, nil)
    local dup = route(dupGraph, 10, 0, 90, 0)
    assert(dup and math.abs(dup.cost - 80) < 1e-6, "bridge cost：與官方街重合的 snap 段照官方算")
    local through = route(dupGraph, -25, 0, 125, 0)
    assert(through and math.abs(through.len - 150) < 1e-6 and math.abs(through.cost - 150) < 1e-6,
        "bridge cost：與官方街重合的邊照官方算，實得 " .. tostring(through and through.cost))
    -- 起點在 bridge 段上時兩個種子都要加權：西種子 10 m＋官方 122 m vs 東種子 90 m＋官方 38 m。
    -- 加權後 11+122=133 < 99+38=137 走西；種子不加權會變 132 > 128 走東。終點在 bridge（注入邊）對稱。
    local seedGraph = buildAll({
        { name = "", src = "M", width = 6, segSurface = { "paved" }, bridge = true, pts = { 0, 0, 100, 0 } },
        { name = "W", src = "M", width = 6, segSurface = { "paved" }, pts = { 0, 0, 0, -30 } },
        { name = "S", src = "M", width = 6, segSurface = { "paved" }, pts = { 0, -30, 100, -30 } },
        { name = "E", src = "M", width = 6, segSurface = { "paved" }, pts = { 100, -30, 100, 0 } },
    }, nil)
    local west = route(seedGraph, 10, 0, 92, -30)
    assertRouteMetadata(west, "起點種子")
    assert(math.abs(west.len - 132) < 1e-6 and west.pts[3] == 0,
        "bridge cost：起點在 bridge 上，兩個種子都加權後走西端，實得 len " .. west.len)
    local westIn = route(seedGraph, 92, -30, 10, 0)
    assertRouteMetadata(westIn, "終點注入邊")
    assert(math.abs(westIn.len - 132) < 1e-6 and westIn.pts[#westIn.pts - 3] == 0,
        "bridge cost：終點在 bridge 上，注入邊加權後從西端進，實得 len " .. westIn.len)
    -- 起點 snap 在 bridge 段上（起點種子 gA/gB 與回溯都要加權）、終點在官方段；同段直達也加權
    local g = buildAll({
        { name = "", src = "M", width = 7, segSurface = { "paved" }, bridge = true, pts = { 0, 0, 100, 0 } },
        { name = "Official", src = "M", width = 7, segSurface = { "paved" }, pts = { 100, 0, 200, 0 } },
    }, nil)
    local mixed = route(g, 50, 0, 150, 0)
    assertRouteMetadata(mixed, "起點在 bridge")
    assert(math.abs(mixed.len - 100) < 1e-6 and math.abs(mixed.cost - 105) < 1e-6,
        "bridge cost：50 m bridge＋50 m 官方＝cost 105，實得 " .. mixed.cost)
    local back = route(g, 150, 0, 50, 0)
    assert(back and math.abs(back.cost - 105) < 1e-6, "bridge cost：終點在 bridge（注入邊）也加權，實得 " .. back.cost)
    local same = route(g, 10, 0, 90, 0)
    assert(same and math.abs(same.cost - 88) < 1e-6, "bridge cost：同段直達 80 m＝88，實得 " .. same.cost)
end

--------------------------------------------------------------------------------
-- 二十五之三、maxSnap（nav API v10 requestDetour 第 8 參）：起點候選投影距離超過上限者不參賽。
-- 重現 AutoDrive 拖車調頭 why=far：避讓圈在車尾，往前要繞 2700 m 合法迴圈；不設上限時 A* 寧可拿 100 m 外的
-- 路當起點（200 m＋approach 12×100＝1400）。最近候選也超過上限時照舊（消費者看 snapDist 拒收）。
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Main", src = "M", width = 8, pts = { -200, 0, 100, 0 } },
        { name = "Spur", src = "M", width = 8, pts = { 100, 0, 300, 0 } },
        { name = "Loop", src = "M", width = 8, pts = { -200, 0, -200, 1000, 300, 1000, 300, 0 } },
    }, nil)
    local old = mod.findRoute(g, 0, 0, 300, 0, 13, 0, 12, 12)
    assertRouteMetadata(old, "maxSnap 不設")
    assert(math.abs(old.snapDist - 100) < 1e-6 and old.avoidPenalty == 0,
        "maxSnap：不設上限＝舊行為，起點跳到 100 m 外，實得 snapDist " .. old.snapDist)
    local capped = mod.findRoute(g, 0, 0, 300, 0, 13, 0, 12, 12, nil, 20)
    assertRouteMetadata(capped, "maxSnap 20")
    assert(capped.snapDist < 1e-6 and capped.avoidPenalty == 0 and math.abs(capped.len - 2700) < 1e-6,
        "maxSnap：上限 20 m＝從車下的路走合法迴圈，實得 snapDist " .. capped.snapDist .. " len " .. capped.len)
    assert(capped.pts[3] < 0, "maxSnap：合法迴圈先往西（不穿車尾避讓圈）")
    -- 最近候選也超過上限（車在路外 50 m）：與不設上限逐欄相同
    local offA = mod.findRoute(g, 0, 50, 300, 0, 13, 0, 12, 12)
    local offB = mod.findRoute(g, 0, 50, 300, 0, 13, 0, 12, 12, nil, 20)
    assert(offA and offB and offB.snapDist > 20 and offA.snapDist == offB.snapDist and offA.len == offB.len,
        "maxSnap：最近候選也超過上限時照舊回路線（snapDist " .. tostring(offB and offB.snapDist) .. "）")
end

--------------------------------------------------------------------------------
-- 二十六、正式 generated Lua × runtime cross-language 契約：直接由 generated
-- geometrySet 反建官方 q2 streets（街名全改譯名），再跑 production apply。
-- 這會抓 generator/Lua 在量化、width、segment identity 任一字元漂移。
--------------------------------------------------------------------------------
do
    local patchPath =
        "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/shared/MinidoracatMiniMapRoadPatches.lua"
    dofile(patchPath)
    local patch = MinidoracatMiniMapRoadPatches
    assert(patch and patch.auditSha256
        == "1b3799362ed08e2a8de45a675930a2399e41bbeb1ca05c9717a2b12894a9f589",
        "正式 RoadPatch：綁定 42.23.0 streets.xml（非鐵路幾何與 42.21 相同）、42.22.2 surfaces 的 dirt-edge v2 audit")
    -- 42.21 官方只改 Oak St 東端與 Flaherty Road 中段；任一條仍是 42.20 幾何，
    -- 遊戲內 fingerprint 就不符、整包 fail closed 退回 raw 路網（0928 E2E 實測）。
    local oakSt = "11:21922:13270:21922:13468:21928:13482:21938:13494:21954:13502:23219:13502:23238:13510:23262:13535:23285:13546:24220:13546:24220:13792|w:16"
    local flaherty = "4:16200:20988:16200:22236:16208:22279:16208:22394|w:16"
    assert(patch.geometrySet[oakSt] and patch.geometrySet[flaherty],
        "正式 RoadPatch：geometrySet 必含 42.21 Oak St／Flaherty Road 幾何")
    -- Old Muldraugh Station Branch Line 是鐵軌（E2E branchline-sp），不得進道路集合。
    assert(patch.geometryCount == 1088 and not patch.geometrySet["19:23798:21280:23749:21231:23749:20961:23631:20843:22781:20843:22045:20107:22045:19496:22071:19470:22071:19174:22108:19137:22196:19137:22205:19128:22205:18514:22205:18246:22294:18157:23094:18157:23150:18101:24124:18101:24210:18015|w:6"],
        "正式 RoadPatch：Branch Line 已歸鐵路、不在 geometrySet")
    -- 統一漢化 v3.35 仍帶 42.20.4 版這兩條；legacy 要把舊指紋換回上面兩條現行街道。
    local legacyTargets = {}
    for old, entry in pairs(patch.legacy) do
        assert(not patch.geometrySet[old], "正式 RoadPatch：legacy 舊指紋不可同時是現行街道")
        legacyTargets[mod.fingerprintKey(entry)] = true
    end
    assert(patch.legacyCount == 2 and legacyTargets[oakSt] and legacyTargets[flaherty],
        "正式 RoadPatch：legacy 42.20.4 Oak St／Flaherty Road 換算為現行幾何")
    local streets = {}

    for member in pairs(patch.geometrySet) do
        local geometry, widthQ = member:match("^(.-)|w:(%-?%d+)$")
        assert(geometry and widthQ, "正式 RoadPatch：geometry member 格式")
        local pts = {}
        local field = 0
        for token in geometry:gmatch("[^:]+") do
            field = field + 1
            if field > 1 then pts[#pts + 1] = assert(tonumber(token)) / 2 end
        end
        assert(#pts / 2 == tonumber(geometry:match("^(%d+):")),
            "正式 RoadPatch：點數前綴與 full geometry 一致")
        streets[#streets + 1] = {
            name = "翻譯街名 " .. #streets, src = patch.targetSrc,
            width = tonumber(widthQ) / 2, pts = pts,
        }
    end
    streets[#streets + 1] = {
        name = "Third-party map road", src = "OtherMap", width = 6,
        pts = { -100, -100, -50, -50 },
    }
    assert(#streets == patch.geometryCount + 1, "正式 RoadPatch：usable geometry set 數量")
    local ok, state = mod.applyRoadPatches(streets, patch)
    assert(ok and state == "applied",
        "正式 RoadPatch：runtime fingerprint/identity 全數命中，實得 " .. tostring(state))
    local metadataCount = 0
    for i = 1, patch.geometryCount do
        local street = streets[i]
        for si = 1, #street.pts / 2 - 1 do
            metadataCount = metadataCount + 1
            assert(street.segSurface[si] ~= nil and street.segWidth[si] > 0,
                "正式 RoadPatch：每個官方非鐵路 segment 有 metadata")
        end
    end
    assert(metadataCount == patch.surfaceCount,
        "正式 RoadPatch：surface metadata 數量與宣告一致")
    assert(#streets == patch.geometryCount + 1 + patch.addCount + patch.bridgeCount,
        "正式 RoadPatch：add/bridge 條目 append 至 patched 表尾")
    -- 遊戲內 makeWinnerOf 恆有效（缺失即不建圖），官方圖必走同一條 300 格覆蓋預切；
    -- nil 會漏掉切點吸附（0915 Elder Road 就是這樣在離線全綠、遊戲內斜穿草地）。
    local officialBuilder = mod.newBuild(streets, function(_, _, src) return src end)
    for _ = 1, 100000 do
        if mod.step(officialBuilder, 5000) then break end
    end
    assert(officialBuilder.phase == "done", "正式 RoadPatch：官方 geometry 建圖完成")
    print("official nav pairScan=" .. officialBuilder.pairScanWork
        .. " pairUnique=" .. officialBuilder.pairWork
        .. " peakBucket=" .. officialBuilder.peakBucket
        .. " bucketRefs=" .. officialBuilder.bucketReferenceCount
        .. " cutRecords=" .. officialBuilder.cutRecords
        .. " maxCutsPerSegment=" .. officialBuilder.maxCutsPerSegment
        .. " epMoveCount=" .. officialBuilder.epMoveCount
        .. " keptEnds=" .. tostring(officialBuilder.keptEnds))
    -- Elder Road（0915 截圖 3651,11400）：官方圖上仍沿 y=11399.5，不是 Main St 切點被
    -- 拖走後的斜線；起錨就在車位下方。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 3651, 3890 }, { 3890, 3651 } }) do
            local r = mod.findRoute(g, ends[1], 11400, ends[2], 11399.5, nil, nil, nil, 12)
            assertRouteMetadata(r, "Elder Road")
            assert(r.snapDist < 1, "Elder Road：起錨在路上，實得 " .. r.snapDist)
            for i = 2, #r.pts, 2 do
                assert(math.abs(r.pts[i] - 11399.5) < 1, "Elder Road：路線留在路面中線")
            end
        end
    end
    -- R6（2026-10-20 使用者裁定）：Bone St 停車帶 bridge c:8a9b2d…（x≈13171）只比 Bone St（x 13163）短 2 m，
    -- bridge 多算一成後 Cows Lament→Tanner 走 Bone St；6 條 bridge 都不刪、端點對端點仍走它。
    do
        local g = officialBuilder.graph
        local flagged = 0
        for i = 1, #streets do
            if streets[i].bridge then flagged = flagged + 1 end
        end
        assert(flagged == patch.bridgeCount and flagged == 6, "R6：applyRoadPatches 只給 6 條 bridge 帶旗標，實得 " .. flagged)
        local function nearLine(r, x, y, tol)
            local p = r.pts
            for i = 1, #p / 2 - 1 do
                if mod.projPointSeg(x, y, p[i * 2 - 1], p[i * 2], p[i * 2 + 1], p[i * 2 + 2]) <= tol * tol then
                    return true
                end
            end
            return false
        end
        for _, ends in ipairs({ { 13111.5, 1262.5, 13282, 1306 }, { 13282, 1306, 13111.5, 1262.5 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "R6 Bone St")
            assert(not nearLine(r, 13171, 1275, 2) and nearLine(r, 13163, 1275, 0.5),
                "R6：路線走 Bone St 中線 x13163、不走停車帶 bridge x13171")
        end
        for i = 1, patch.bridgeCount do
            local p = patch.bridge[i].pts
            local n = #p / 2
            local L = 0
            for k = 1, n - 1 do
                L = L + math.sqrt((p[k * 2 + 1] - p[k * 2 - 1]) ^ 2 + (p[k * 2 + 2] - p[k * 2]) ^ 2)
            end
            local half, mx, my = L / 2, nil, nil
            for k = 1, n - 1 do
                local l = math.sqrt((p[k * 2 + 1] - p[k * 2 - 1]) ^ 2 + (p[k * 2 + 2] - p[k * 2]) ^ 2)
                if half <= l then
                    mx = p[k * 2 - 1] + (p[k * 2 + 1] - p[k * 2 - 1]) * half / l
                    my = p[k * 2] + (p[k * 2 + 2] - p[k * 2]) * half / l
                    break
                end
                half = half - l
            end
            local r = mod.findRoute(g, p[1], p[2], p[n * 2 - 1], p[n * 2], nil, nil, nil, 12)
            assert(r and math.abs(r.len - L) < 1 and nearLine(r, mx, my, 1.5) and r.cost > r.len,
                "R6：bridge " .. patch.bridge[i].id:sub(1, 10) .. " 仍可達、端點對端點仍走它且多算成本")
        end
    end
    -- snapDist 離線重現（AutoDrive 2026-09-01 回報：車在 (10716,9756) 目標
    -- (10744.8,9717.5) 拿到 19 格外的舊起錨）：官方 geometry＋RoadPatch 下該座標
    -- 的最近邊投影距離 1.5 格，重算後路線起點必在一個路幅內，且 snapDist 就是
    -- 起點到 pts[1] 的實距。
    do
        local g = officialBuilder.graph
        local r = mod.findRoute(g, 10716, 9756, 10744.8, 9717.5)
        assertRouteMetadata(r, "snapDist 重現")
        local dx, dy = 10716 - r.pts[1], 9756 - r.pts[2]
        assert(math.abs(r.snapDist - math.sqrt(dx * dx + dy * dy)) < 1e-9,
            "snapDist 重現：等於起點到 pts[1] 的直線距離")
        assert(r.snapDist < 2,
            "snapDist 重現：重算後起錨在 2 格內（實得 " .. tostring(r.snapDist) .. "）")
    end
    -- KY-1394雙線路口缺直通：S 1st St與Dixie兩端只接到各自近側公路，
    -- 南北200m原會繞到東方換線，玩家原始導航呈三角倒鉤；必須在路口直接接通。
    do
        local g = officialBuilder.graph
        for _, endpoints in ipairs({ { 3350, 3550 }, { 3550, 3350 } }) do
            local sy, ty = endpoints[1], endpoints[2]
            local r = mod.findRoute(g, 12513, sy, 12513, ty, nil, nil, nil, 12)
            assertRouteMetadata(r, "S 1st–Dixie跨KY-1394")
            assert(math.abs(r.len - 200) < 1,
                "KY-1394路口：南北直通200m，不繞到東方折返；實得 " .. r.len)
            for i = 1, #r.pts, 2 do
                assert(math.abs(r.pts[i] - 12513) < 1,
                    "KY-1394路口：行駛線留在南北道路，不出現東向倒鉤")
                if i > 1 then
                    assert((r.pts[i + 1] - r.pts[i - 1]) * (ty - sy) >= 0,
                        "KY-1394路口：南北雙向都不沿路線倒退")
                end
            end
        end
        -- 新的南北接線不能讓東西直行改走另一側公路或繞進支路。
        for _, y in ipairs({ 3445, 3455 }) do
            for _, endpoints in ipairs({ { 12400, 12620 }, { 12620, 12400 } }) do
                local r = mod.findRoute(g, endpoints[1], y, endpoints[2], y, nil, nil, nil, 12)
                assertRouteMetadata(r, "KY-1394東西直行")
                assert(math.abs(r.len - 220) < 1, "KY-1394東西直行仍為220m")
                for i = 2, #r.pts, 2 do
                    assert(math.abs(r.pts[i] - y) < 3,
                        "KY-1394東西直行保持原側道路，不多繞一圈")
                end
            end
        end
    end
    -- KY-841 × Terminal Dr／South Park Road 缺分隔帶接線（2026-09-30 玩家回報「繞路」）：
    -- 兩端只各接近側車道（對側 13 格超過吸附容差），South Park→Terminal 側停靠點原本沿
    -- 南側車道西行約 287 格換線再折回（640m）。必須在 x=15600 直穿，且東西直行不受影響。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 15600, 3400, 15601, 3324 }, { 15601, 3324, 15600, 3400 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "KY-841×Terminal Dr 分隔帶")
            assert(r.len < 80, "KY-841路口：直穿分隔帶，不西行換線折回；實得 " .. r.len)
            for i = 1, #r.pts, 2 do
                assert(math.abs(r.pts[i] - 15600) < 2,
                    "KY-841路口：行駛線留在 x=15600 南北道路，不沿 KY-841 繞行")
            end
        end
        -- 南側車道在 x15313／15898 的頂點被吸到北線（0924a 記錄的雙線 Z 字）：1002x 起原頂點
        -- 留在原線、另接短接線，東西直行兩線都是水平，也不在新接線的兩個穿越點換到對側。
        for _, y in ipairs({ 3325, 3335 }) do
            local other = y == 3325 and 3335 or 3325
            for _, xs in ipairs({ { 15590, 15750 }, { 15750, 15590 } }) do
                local r = mod.findRoute(g, xs[1], y, xs[2], y, nil, nil, nil, 12)
                assertRouteMetadata(r, "KY-841東西直行")
                assert(math.abs(r.len - 160) < 2, "KY-841東西直行仍約160m；實得 " .. r.len)
                for i = 1, #r.pts, 2 do
                    assert(not (math.abs(r.pts[i] - 15600) < 0.5 and math.abs(r.pts[i + 1] - other) < 0.5),
                        "KY-841東西直行不借新接線換到對側車道")
                    assert(math.abs(r.pts[i + 1] - y) < 1, "KY-841東西直行留在本側車道，y=" .. r.pts[i + 1])
                end
            end
        end
        -- 南線整段（跨過兩個被吸附的頂點 x15313／15898）：舊版畫成 (15320,3325)→(15600,3335)→
        -- (15890,3325) 的 V 形，車道線跨過分隔帶。
        for _, xs in ipairs({ { 15320, 15890 }, { 15890, 15320 } }) do
            local r = mod.findRoute(g, xs[1], 3336, xs[2], 3336, nil, nil, nil, 12)
            assertRouteMetadata(r, "KY-841南線全段")
            assert(math.abs(r.len - 570) < 1, "KY-841南線全段約570m；實得 " .. r.len)
            for i = 2, #r.pts, 2 do
                assert(math.abs(r.pts[i] - 3335) < 1, "KY-841南線全段不斜跨分隔帶，y=" .. r.pts[i])
            end
        end
    end
    -- Station Link Road 南端（AutoDrive 1002x 玩家截圖「太早改道」）：官方 (12517.5,2398)→(12517.5,2509)
    -- 的南端與 S 1st St 起點、3rd St、Train Station Access Road 合成路口點 (12513,2514)；舊版整段
    -- 109 格拉斜，y2489 時線在路面西緣 x12514，靠右車道落到人行道。路面 x12514–12520。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 12517.5, 2420, 12513, 2700 }, { 12513, 2700, 12517.5, 2420 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Station Link Road 南端")
            local kept = false
            for _, y in ipairs({ 2430, 2470, 2489, 2500, 2505 }) do
                local x
                for i = 1, #r.pts - 3, 2 do
                    local ay, by = r.pts[i + 1], r.pts[i + 3]
                    if (ay - y) * (by - y) <= 0 and ay ~= by then
                        x = r.pts[i] + (r.pts[i + 2] - r.pts[i]) * (y - ay) / (by - ay)
                        break
                    end
                end
                assert(x and math.abs(x - 12517.5) < 0.01,
                    ("Station Link Road：路口以北 y=%d 的線留在路面中線 x12517.5，實得 %s"):format(y, tostring(x)))
            end
            for i = 1, #r.pts, 2 do
                if math.abs(r.pts[i] - 12517.5) < 0.01 and math.abs(r.pts[i + 1] - 2509) < 0.01 then kept = true end
            end
            assert(kept, "Station Link Road：路線經過原南端 (12517.5,2509) 再接到路口")
            assert(math.abs(r.len - 281.7) < 1, "Station Link Road：長度約 89＋6.7＋186；實得 " .. r.len)
        end
    end
    -- KY-1394 分流點（12067,3173→12062／12072,3180）：兩條車道起點互相 T 字投影到對方的分流段，
    -- 舊版每條車道都被拉到對側、整段 125 格斜成 X 形。保留原端點後，往西車道的路線經西分流段
    -- 接到 (12062,3180)、往東車道經東分流段接到 (12072,3180)，分流點以南沿各自車道直行。
    -- 同一個原端點要整點一致保留：只保留車道那一段時，分流段仍被拉往對側，路線先往對側再折回。
    do
        local g = officialBuilder.graph
        for _, c in ipairs({ { 12062, 12067.5, math.huge }, { 12072, -math.huge, 12066.5 } }) do
            local lane, loX, hiX = c[1], c[2], c[3]
            local r = mod.findRoute(g, 12067, 3050, lane, 3300, nil, nil, nil, 12)
            assertRouteMetadata(r, "KY-1394 分流點")
            local reached = false
            for i = 1, #r.pts, 2 do
                local x, y = r.pts[i], r.pts[i + 1]
                assert(not (y > 3173 and y < 3180 and x > loX and x < hiX),
                    ("KY-1394 分流點：往 x%d 的路線不先折到對側分流段 (%s,%s)"):format(lane, x, y))
                if y >= 3180 then
                    assert(math.abs(x - lane) < 0.01, ("KY-1394 分流點：y≥3180 沿車道 x%d，實得 (%s,%s)"):format(lane, x, y))
                    reached = reached or math.abs(y - 3180) < 0.01
                end
            end
            assert(reached, "KY-1394 分流點：路線經過車道原起點 (" .. lane .. ",3180)")
        end
    end
    -- Rosewood Road（AutoDrive 玩家回報：往南、往北都「偵測到前方障礙」、繞進路旁草地）：官方
    -- (8273,11780)→(8273,11982) 在 y11982 轉東；轉角被併到 4 格外的 Angel Road 端點 (8269,11982)，
    -- w8 橫拖恰為半寬 4.0，舊版整段 202 格斜到路緣（路面 x8270–8275），靠右車道落進草地與西側路燈列。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 8272, 11832, 8345, 12231 }, { 8347, 12100, 8273, 11800 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Rosewood Road")
            local corner = false
            for i = 1, #r.pts, 2 do
                local x, y = r.pts[i], r.pts[i + 1]
                if y < 11982 then
                    assert(math.abs(x - 8273) < 0.01, ("Rosewood Road：南北段留在路面中線 x8273，實得 (%s,%s)"):format(x, y))
                end
                corner = corner or (math.abs(x - 8273) < 0.01 and math.abs(y - 11982) < 0.01)
            end
            assert(corner, "Rosewood Road：路線在原轉角 (8273,11982) 轉彎，不繞到 Angel Road 端點")
        end
    end
    -- 同類分隔帶缺接線四處（2026-09-30 全圖掃描：兩條支路端點同軸對望 ≤30 格、連線穿過 ≥2 條他街、
    -- 分隔帶實地是鋪面／礫石、worldmap 也畫了道路多邊形）。修前 100m 的南北查詢：Nelson 214.5、
    -- Old Market 1530.7、Birdsong 1294.4；Hay St→Valley St 不連通（Donkey Road＋Valley St 是孤島）。
    -- 被穿越的每條東西道路：長度不變、不經過本案接線在其他道路上的穿越點（不借接線換線）。
    -- KY-1394 兩線在 x12220 附近被既有的頂點吸附拉斜（0924a，修補前後同長），Nelson 的東西窗從 x12252 起。
    do
        local g = officialBuilder.graph
        for _, c in ipairs({
            { "Nelson St–Lower River Road", 12282, 3400, 12282, 3500, 100, { 3445, 3455 }, 12252, 12362 },
            { "Old Market St–Corn Road", 13652, 3400, 13652.5, 3500, 100, { 3445, 3455 }, 13572, 13732 },
            { "Birdsong Road–Smuggler's Road", 14535, 3400, 14535, 3500, 100, { 3445, 3455, 3466 }, 14455, 14615 },
            { "Hay St–Valley St", 2952, 14450, 2953, 14600, 150.2, { 14501, 14518 }, 2872, 3032 },
        }) do
            local name, cx = c[1], (c[2] + c[4]) / 2
            for _, rev in ipairs({ false, true }) do
                local sx, sy, tx, ty = c[2], c[3], c[4], c[5]
                if rev then sx, sy, tx, ty = tx, ty, sx, sy end
                local r = mod.findRoute(g, sx, sy, tx, ty, nil, nil, nil, 12)
                assertRouteMetadata(r, name)
                assert(r.len < c[6] + 1, name .. "：直穿分隔帶，不沿公路繞行；實得 " .. r.len)
                for i = 1, #r.pts, 2 do
                    assert(math.abs(r.pts[i] - cx) < 1.5, name .. "：行駛線留在南北道路")
                    if i > 1 then
                        assert((r.pts[i + 1] - r.pts[i - 1]) * (ty - sy) >= 0, name .. "：不沿路線倒退")
                    end
                end
            end
            for _, y in ipairs(c[7]) do
                for _, xs in ipairs({ { c[8], c[9] }, { c[9], c[8] } }) do
                    local r = mod.findRoute(g, xs[1], y, xs[2], y, nil, nil, nil, 12)
                    assertRouteMetadata(r, name .. " 東西直行")
                    assert(math.abs(r.len - (c[9] - c[8])) < 3, name .. "：東西直行長度不變；實得 " .. r.len)
                    for i = 1, #r.pts, 2 do
                        assert(math.abs(r.pts[i] - cx) >= 1 or math.abs(r.pts[i + 1] - y) < 1,
                            name .. "：東西直行不借新接線換到其他道路")
                    end
                end
            end
        end
    end
    -- Station Road 礫石路彎道（2026-09-30 玩家回報；AutoDrive E2E 同案三批在 (11044,9142–9155)
    -- 開進田地 StopStuck）：官方線過了 y≈9043 仍直行、彎道偏西 2–8 格，再以 L 角
    -- (11001,9094)→(11044.5,9094)→(11044.5,9152) 穿過田地。三個橫截面取自 pinned floor raster
    -- 的礫石路帶；雙向都要穿過路帶、不再經過 L 角舊頂點，南段 251 段1／2 保留供街道搜尋。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 10963, 8900, 11044.5, 9250 }, { 11044.5, 9250, 10963, 8900 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Station Road 彎道")
            assert(r.len < 390, "Station Road：沿彎道約 378m，不走 L 角（413m）；實得 " .. r.len)
            for _, band in ipairs({
                { 9057.5, 10968, 10973 },
                { 9094.5, 11000, 11007 },
                { 9130.5, 11030, 11036 },
            }) do
                local crossed = false
                for i = 1, #r.pts - 2, 2 do
                    local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
                    if (y0 < band[1] and y1 >= band[1]) or (y1 < band[1] and y0 >= band[1]) then
                        local x = x0 + (x1 - x0) * (band[1] - y0) / (y1 - y0)
                        assert(x >= band[2] and x < band[3],
                            "Station Road：導航線需留在礫石路帶，y=" .. band[1] .. " x=" .. x)
                        assert(not crossed, "Station Road：不以折返取代彎道")
                        crossed = true
                    end
                end
                assert(crossed, "Station Road：雙向都穿過彎道橫截面 y=" .. band[1])
            end
            for i = 1, #r.pts, 2 do
                local x, y = r.pts[i], r.pts[i + 1]
                assert(not (math.abs(y - 9094) < 0.5
                    and (math.abs(x - 11044.5) < 0.5 or math.abs(x - 11001) < 0.5)),
                    "Station Road：路線不再經過 L 角舊頂點")
            end
        end
        local north, south
        for i = 1, patch.geometryCount do
            local pts = streets[i].pts
            if #pts == 28 and pts[1] == 10963 and pts[2] == 8771 then north = streets[i] end
            if #pts == 8 and pts[1] == 11044.5 and pts[2] == 9096 then south = streets[i] end
        end
        assert(north and south, "Station Road：找到官方 252／251 兩段")
        for si = 1, 13 do
            assert(north.segRemoved[si], "Station Road：252 全部 13 段由人工折線取代")
        end
        assert(south.segRemoved[1] and not south.segRemoved[2] and not south.segRemoved[3],
            "Station Road：251 只移除段0，段1／2 保留")
        assert(mod.streetSearchable(south), "Station Road：保留段讓街道仍可搜尋")
    end
    -- Deer Trail Road 兩個彎（2026-09-30 伺服器玩家回報「這兩個彎自動駕駛會飛出去」，AutoDrive E2E
    -- 同路段重現兩段 isDoingOffroad）：官方 4 點線的東北角 (6394.5,10494.5) 在礫石路帶外 7.4 格、
    -- 西南角 (6295.5,10594) 也在路帶外；實際路從 x≈6420 就轉向西南、到 y≈10611 才接回 x6295.5。
    -- 橫截面取自 pinned floor raster；雙向都要穿過路帶、不經過兩個舊角點。段0 保留供街道搜尋，
    -- 其北端殘段要被吸到新線上：兩個舊角附近不得留下度數 1 的懸空節點。
    do
        local g = officialBuilder.graph
        local function crossAt(r, axis, at)
            local hit, n = nil, 0
            for i = 1, #r.pts - 2, 2 do
                local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
                local a0, a1, b0, b1 = y0, y1, x0, x1
                if axis == "x" then a0, a1, b0, b1 = x0, x1, y0, y1 end
                if (a0 < at and a1 >= at) or (a1 < at and a0 >= at) then
                    hit, n = b0 + (b1 - b0) * (at - a0) / (a1 - a0), n + 1
                end
            end
            return hit, n
        end
        for _, ends in ipairs({ { 6700, 10494.5, 6295.5, 10900 }, { 6295.5, 10900, 6700, 10494.5 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Deer Trail Road 彎道")
            for _, band in ipairs({
                { "x", 6400.5, 10499, 10507 },
                { "y", 10503.5, 6392, 6407 },
                { "y", 10539.5, 6346, 6355 },
                { "y", 10593.5, 6300, 6308 },
            }) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1, "Deer Trail Road：穿過橫截面 " .. band[1] .. "=" .. band[2] .. " 一次，實得 " .. n)
                assert(v >= band[3] and v < band[4],
                    "Deer Trail Road：導航線需留在礫石路帶，" .. band[1] .. "=" .. band[2] .. " 交點 " .. v)
            end
            for i = 1, #r.pts, 2 do
                local x, y = r.pts[i], r.pts[i + 1]
                assert(not ((math.abs(x - 6394.5) < 0.5 and math.abs(y - 10494.5) < 0.5)
                    or (math.abs(x - 6295.5) < 0.5 and math.abs(y - 10594) < 0.5)),
                    "Deer Trail Road：路線不再經過兩個舊角點")
            end
        end
        for node = 1, g.nodeCount do
            local x, y = g.nx[node], g.ny[node]
            if x > 6280 and x < 6440 and y > 10480 and y < 10630 then
                local deg, e = 0, g.adjHead[node]
                while e ~= 0 do deg, e = deg + 1, g.adjNext[e] end
                assert(deg ~= 1, ("Deer Trail Road：彎道附近不得有懸空殘段端點 (%.1f,%.1f)"):format(x, y))
            end
        end
        local deer
        for i = 1, patch.geometryCount do
            local pts = streets[i].pts
            if #pts == 8 and pts[1] == 6295.5 and pts[2] == 11197 then deer = streets[i] end
        end
        assert(deer, "Deer Trail Road：找到官方 543")
        assert(not deer.segRemoved[1] and deer.segRemoved[2] and deer.segRemoved[3],
            "Deer Trail Road：只保留段0（南北段），段1／2 由人工折線取代")
        assert(mod.streetSearchable(deer), "Deer Trail Road：保留段讓街道仍可搜尋")
    end
    -- Salt River Road 東北角（AutoDrive E2E 隨機路線同角 8 次 StopStuck）：官方 423 是
    -- (12878.5,6900)→(13200,6900)→(13200,6469) 的直角 L，角點在樹林、離路帶 12.7 格；實際礫石路
    -- 從 y≈6867 往西南彎、到 x≈13167 併回 y6900。橫截面取自 pinned floor raster，雙向都要穿過路帶、
    -- 不經舊角點；423 兩段都由人工折線取代，同名的 424 保留供街道搜尋。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 12950, 6900, 13200, 6700 }, { 13200, 6700, 12950, 6900 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Salt River Road 彎道")
            for _, band in ipairs({
                { "y", 6870.5, 13195, 13203 },
                { "y", 6880.5, 13190, 13198 },
                { "y", 6888.5, 13183, 13193 },
                { "x", 13180.5, 6890, 6898 },
            }) do
                local hit, n = nil, 0
                for i = 1, #r.pts - 2, 2 do
                    local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
                    local a0, a1, b0, b1 = y0, y1, x0, x1
                    if band[1] == "x" then a0, a1, b0, b1 = x0, x1, y0, y1 end
                    if (a0 < band[2] and a1 >= band[2]) or (a1 < band[2] and a0 >= band[2]) then
                        hit, n = b0 + (b1 - b0) * (band[2] - a0) / (a1 - a0), n + 1
                    end
                end
                assert(n == 1, "Salt River Road：穿過橫截面 " .. band[1] .. "=" .. band[2] .. " 一次，實得 " .. n)
                assert(hit >= band[3] and hit < band[4],
                    "Salt River Road：導航線需留在礫石路帶，" .. band[1] .. "=" .. band[2] .. " 交點 " .. hit)
            end
            for i = 1, #r.pts, 2 do
                assert(not (math.abs(r.pts[i] - 13200) < 0.5 and math.abs(r.pts[i + 1] - 6900) < 0.5),
                    "Salt River Road：路線不再經過 L 角舊頂點")
            end
        end
        local l, kept
        for i = 1, patch.geometryCount do
            local pts = streets[i].pts
            if #pts == 6 and pts[1] == 12878.5 and pts[2] == 6900 then l = streets[i] end
            if #pts == 22 and pts[1] == 12300 and pts[2] == 7216 then kept = streets[i] end
        end
        assert(l and kept, "Salt River Road：找到官方 423／424")
        assert(l.segRemoved[1] and l.segRemoved[2], "Salt River Road：423 兩段由人工折線取代")
        assert(mod.streetSearchable(kept), "Salt River Road：同名 424 讓街道仍可搜尋")
    end
    -- River Walk Road 河岸彎：官方與 worldmap 都畫直弦，但實際 gravel 在西南側。
    -- 三個橫截面取自 pinned floor raster；驗導航實線在路帶，不釘修補頂點的數量。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({ { 7521, 7000, 7623, 7115 }, { 7623, 7115, 7521, 7000 } }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "River Walk 河岸彎")
            for _, band in ipairs({
                { 7074.5, 7527, 7534 },
                { 7086.5, 7535, 7543 },
                { 7098.5, 7547, 7555 },
            }) do
                local crossed = false
                for i = 1, #r.pts - 2, 2 do
                    local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
                    if (y0 < band[1] and y1 >= band[1]) or (y1 < band[1] and y0 >= band[1]) then
                        local x = x0 + (x1 - x0) * (band[1] - y0) / (y1 - y0)
                        assert(x >= band[2] and x < band[3],
                            "River Walk：導航線需留在真礫石路，y=" .. band[1] .. " x=" .. x)
                        assert(not crossed, "River Walk：不以繞路折返取代正確彎道")
                        crossed = true
                    end
                end
                assert(crossed, "River Walk：雙向都通過河岸彎，不能斷路或改走遠路")
            end
            for i = 1, #r.segSurface do
                assert(r.segSurface[i] == "gravel", "River Walk：彎道與兩端沿用實際礫石路面")
            end
        end
    end
    -- 2026-10-06 AutoDrive 復盤（route_faults scan＋pinned raster）路網資料修補十處：每處雙向穿過
    -- raster 橫截面、不經舊頂點／舊接線、保留段可搜尋。橫截面數值取自 pinned floor raster 逐列量測。
    do
        local g = officialBuilder.graph
        local function crossAt(r, axis, at)
            local hit, n = nil, 0
            for i = 1, #r.pts - 2, 2 do
                local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
                local a0, a1, b0, b1 = y0, y1, x0, x1
                if axis == "x" then a0, a1, b0, b1 = x0, x1, y0, y1 end
                if (a0 < at and a1 >= at) or (a1 < at and a0 >= at) then
                    hit, n = b0 + (b1 - b0) * (at - a0) / (a1 - a0), n + 1
                end
            end
            return hit, n
        end
        local function hasPoint(r, x, y)
            for i = 1, #r.pts, 2 do
                if math.abs(r.pts[i] - x) < 0.5 and math.abs(r.pts[i + 1] - y) < 0.5 then return true end
            end
            return false
        end
        -- 框內（不含路線兩端）頂點清單
        local function innerPoints(r, x0, y0, x1, y1)
            local out = {}
            for i = 3, #r.pts - 2, 2 do
                local x, y = r.pts[i], r.pts[i + 1]
                if x >= x0 and x <= x1 and y >= y0 and y <= y1 then out[#out + 1] = { x, y } end
            end
            return out
        end
        local function both(label, sx, sy, tx, ty, check)
            for _, rev in ipairs({ false, true }) do
                local a, b, c, d = sx, sy, tx, ty
                if rev then a, b, c, d = tx, ty, sx, sy end
                local r = mod.findRoute(g, a, b, c, d, nil, nil, nil, 12)
                assertRouteMetadata(r, label)
                check(r)
            end
        end
        local function findStreet(n, x, y, x2)
            for i = 1, patch.geometryCount do
                local pts = streets[i].pts
                if #pts == n * 2 and pts[1] == x and pts[2] == y and (x2 == nil or pts[3] == x2) then
                    return streets[i]
                end
            end
        end
        local function kept(label, street, removed, n)
            assert(street, label .. "：找到官方街道")
            local set = {}
            for _, si in ipairs(removed) do set[si] = true end
            for si = 1, n do
                assert((street.segRemoved[si] == true) == (set[si] == true),
                    ("%s：段%d 移除狀態不符"):format(label, si - 1))
            end
            assert(mod.streetSearchable(street), label .. "：保留段讓街道仍可搜尋")
        end
        -- ① KY-163／Olin Road／Long Needle Road 三端點 (5454,5836)／(5462,5836)／(5458,5840) 互不相接，
        -- 舊版併在 (5454,5836) 並留 (5458,5840) 斜接線（折 135°、短臂 5.7）；真路口在 (5458,5836)。
        for _, c in ipairs({ { 5458, 5900, 5600, 5836 }, { 5458, 5900, 5300, 5836 }, { 5300, 5836, 5600, 5836 } }) do
            both("KY-163／Olin／Long Needle 路口", c[1], c[2], c[3], c[4], function(r)
                local inner = innerPoints(r, 5440, 5826, 5476, 5850)
                assert(#inner == 1 and inner[1][1] == 5458 and inner[1][2] == 5836,
                    "KY-163／Olin／Long Needle：路口內唯一頂點是 (5458,5836)，不經舊端點與斜接線")
            end)
        end
        kept("KY-163", findStreet(12, 4274, 6106), { 11 }, 11)
        kept("Olin Road", findStreet(8, 5462, 5836), { 1 }, 7)
        kept("Long Needle Road", findStreet(6, 5458, 5840), { 1 }, 5)
        -- ② Walker Road 西端 (10674,9438.5) 離 N Main St 3.9 格，舊版 85°＋40° 夾 3.9 格的 Z 接線；
        -- 改從 N Main 頂點 (10671,9436) 直接出發，鋪面 y9433–9440（x10680）。
        for _, c in ipairs({ { 10647, 9460, 10800, 9438.5 }, { 10676, 9410, 10800, 9438.5 } }) do
            both("Walker Road 西端", c[1], c[2], c[3], c[4], function(r)
                assert(not hasPoint(r, 10674, 9438.5), "Walker Road：路線不再經過舊西端 (10674,9438.5)")
                -- 框內折角 >10° 的頂點（(10675,9430) 投影到新線的共線切點不算轉角）
                local turns = 0
                for i = 3, #r.pts - 2, 2 do
                    local x, y = r.pts[i], r.pts[i + 1]
                    if x >= 10660 and x <= 10690 and y >= 9425 and y <= 9450 then
                        local ax, ay = x - r.pts[i - 2], y - r.pts[i - 1]
                        local bx, by = r.pts[i + 2] - x, r.pts[i + 3] - y
                        local deg = math.abs(math.deg(math.atan2(ax * by - ay * bx, ax * bx + ay * by)))
                        if deg > 10 then turns = turns + 1 end
                    end
                end
                assert(c[1] ~= 10647 or turns == 1, "Walker Road：西南來車在路口只轉一次，實得 " .. turns)
                local y, n = crossAt(r, "x", 10680.5)
                assert(n == 1 and y >= 9433 and y < 9441, "Walker Road：x=10680.5 交點在鋪面，實得 " .. tostring(y))
            end)
        end
        kept("Walker Road", findStreet(6, 10674, 9438.5), { 1 }, 5)
        -- ③ Long Branch Road 斜段比碎石帶內切約 8 格、穿林；碎石斜帶中心 x＝4170.5＋2×(y−5820)。
        both("Long Branch Road 斜段", 4100, 5817, 4250, 5833, function(r)
            for _, band in ipairs({ { "y", 5824.5, 4172, 4185 }, { "y", 5828.5, 4180, 4193 }, { "x", 4155.5, 5814, 5820 } }) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1 and v >= band[3] and v < band[4],
                    "Long Branch Road：" .. band[1] .. "=" .. band[2] .. " 交點需在碎石帶，實得 " .. tostring(v))
            end
            assert(not hasPoint(r, 4171, 5833), "Long Branch Road：路線不再經過舊角點 (4171,5833)")
        end)
        kept("Long Branch Road", findStreet(60, 5711, 5400), { 15, 16, 17, 18, 21, 22, 23, 32, 33, 37, 38 }, 59)
        -- ④ Fiddler's Trail：官方唯一段 (8343,12323.5)→(10585,12324.5) 寫 width=15、中線偏北 0.5–1.5 格；
        -- 實際鋪面 y12320–12329 全程 10 格、中線 12325。整條換成人工線並以原名接手搜尋（見下方「帶名接手」）。
        local fiddlerOld = findStreet(2, 8343, 12323.5)
        assert(fiddlerOld and fiddlerOld.segRemoved[1] and not mod.streetSearchable(fiddlerOld),
            "Fiddler's Trail：官方唯一段由人工線取代")
        both("Fiddler's Trail", 8400, 12324, 10500, 12324, function(r)
            for i = 1, #r.segWidth do
                assert(r.segWidth[i] == 10, "Fiddler's Trail：路線段寬 10，實得 " .. tostring(r.segWidth[i]))
            end
            for i = 2, #r.pts, 2 do
                assert(r.pts[i] == 12325, "Fiddler's Trail：沿鋪面中線 y12325，實得 " .. r.pts[i])
            end
        end)
        -- ⑤ Old Logging Road 直角 (7679.5,8883.5) 穿林；實際是 R≈25 的碎石斜切彎。
        both("Old Logging Road 彎道", 7800, 8883.5, 7679.5, 9000, function(r)
            for _, band in ipairs({ { "x", 7690.5, 8884, 8893 }, { "y", 8895.5, 7679, 7688 } }) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1 and v >= band[3] and v < band[4],
                    "Old Logging Road：" .. band[1] .. "=" .. band[2] .. " 交點需在碎石帶，實得 " .. tostring(v))
            end
            assert(not hasPoint(r, 7679.5, 8883.5), "Old Logging Road：路線不再經過直角舊頂點")
        end)
        kept("Old Logging Road", findStreet(11, 7871.5, 8566), { 2, 3 }, 10)
        -- ⑥ KY-79／Old State Road 東車道 y6888.5／6888.0 差 0.5 格，舊版東車道直行要過分隔帶再回來；
        -- Trail Link 東端 y6891.5 與跨接 y6888.5 差 3 格（兩個 90° 夾 3 格）。
        both("KY-79 東車道直行", 1975, 6830, 1975, 6950, function(r)
            assert(math.abs(r.len - 120) < 0.5, "KY-79 東車道直行 120 格，實得 " .. r.len)
            for i = 1, #r.pts, 2 do assert(r.pts[i] == 1975, "KY-79 東車道直行不過分隔帶") end
        end)
        for _, c in ipairs({ { 1940, 6891.5, 1975, 6830 }, { 1940, 6891.5, 1975, 6950 } }) do
            both("Trail Link × KY-79 東車道", c[1], c[2], c[3], c[4], function(r)
                assert(hasPoint(r, 1967, 6888.5) and hasPoint(r, 1975, 6888.5)
                    and not hasPoint(r, 1967, 6891.5), "Trail Link：直線跨接 y6888.5，不再夾 3 格短段")
            end)
        end
        kept("KY-79 東線", findStreet(5, 1975, 6888), { 1 }, 4)
        local trailLink = findStreet(2, 1430, 6891.5)
        assert(trailLink and trailLink.segRemoved[1] and not mod.streetSearchable(trailLink),
            "Trail Link Road：唯一官方段由人工折線取代（搜尋由同名人工線接手）")
        kept("Old State Road 西", findStreet(2, 1967, 6480), {}, 1)
        kept("Old State Road 東", findStreet(2, 1975, 6480), {}, 1)
        -- ⑦ KY-1394↔KY-841 兩線在 x12932–12940 斷開，四個端點被併到 (12932,3445)，建圖接線貼著分隔帶邊
        -- 方塊 (12931.5,3448.5)、且有 140° 反折；補 Mainslick↔Dove 在 x12936 鋪面缺口的接線後，四個端點
        -- 沿自身方向接上它，兩車道直行不換線、Mainslick↔Dove 直穿。
        for _, y in ipairs({ 3445, 3455 }) do
            both("KY-1394↔KY-841 直行", 12850, y, 13050, y, function(r)
                assert(math.abs(r.len - 200) < 0.5, "KY-1394↔KY-841：直行 200 格，實得 " .. r.len)
                for i = 2, #r.pts, 2 do assert(r.pts[i] == y, "KY-1394↔KY-841：直行不換車道") end
            end)
        end
        both("Mainslick↔Dove", 12936, 3400, 12936, 3500, function(r)
            assert(math.abs(r.len - 100) < 0.5, "Mainslick↔Dove：直穿 100 格，實得 " .. r.len)
            for i = 1, #r.pts, 2 do assert(r.pts[i] == 12936, "Mainslick↔Dove：在 x12936 鋪面缺口直穿") end
        end)
        -- ⑧ KY-841 南線多餘頂點 (15137,3455)、(15140.5,3455) 與北線轉彎頂點 (15144.5,3445) 都離對向車道 10 格，
        -- 被 T 投影過去、畫出穿分隔帶樹列的接線（修前 x15137／15140.5／15144.5 三條）。北線轉彎頂點移到 y3444
        -- （離南線 11 格），兩車道在這一帶只剩 Masons Lane 正對的分隔帶礫石缺口 x15000 一處連通。
        local crossings = {}
        for node = 1, g.nodeCount do
            local e = g.adjHead[node]
            while e ~= 0 do
                local m = g.adjTo[e]
                local x0, y0, x1, y1 = g.nx[node], g.ny[node], g.nx[m], g.ny[m]
                -- 一端在北線（y3444–3445）、另一端在南線（y3455）的近垂直邊＝兩車道之間的連通
                local lo, hi = math.min(y0, y1), math.max(y0, y1)
                if m > node and lo >= 3443.5 and lo <= 3445.5 and math.abs(hi - 3455) < 1
                    and math.abs(x1 - x0) < 2 then
                    local x = (x0 + x1) / 2
                    if x > 14600 and x < 15300 then crossings[#crossings + 1] = x end
                end
                e = g.adjNext[e]
            end
        end
        assert(#crossings == 1 and crossings[1] == 15000,
            "KY-841：x14600–15300 兩車道只在 Masons Lane 缺口 x15000 連通，實得 " .. table.concat(crossings, ","))
        do
            local r = mod.findRoute(g, 15000, 3500, 14900, 3444.5, nil, nil, nil, 12)
            assertRouteMetadata(r, "Masons Lane→KY-841 北線")
            assert(hasPoint(r, 15000, 3445) and math.abs(r.len - 155) < 1,
                "KY-841：Masons Lane 經分隔帶缺口接北線西行（45＋10＋100），實得 " .. r.len)
            -- 缺口段是人工接線（raster 礫石、寬 6），不是建圖吸附自動補的短接線（會沿用車道的 paved）
            local crossed
            for i = 1, #r.pts - 2, 2 do
                if r.pts[i] == 15000 and r.pts[i + 1] == 3455 and r.pts[i + 3] == 3445 then
                    crossed = r.segSurface[(i + 1) / 2]
                end
            end
            assert(crossed == "gravel", "KY-841：分隔帶缺口段記 gravel，實得 " .. tostring(crossed))
        end
        both("KY-841 北線轉彎", 14900, 3444.5, 15200, 3398, function(r)
            assert(hasPoint(r, 15144.5, 3444) and hasPoint(r, 15162, 3436),
                "KY-841 北線：轉彎沿北線，不經南線")
            for i = 2, #r.pts, 2 do assert(r.pts[i] <= 3445, "KY-841 北線：轉彎不跨到南線") end
        end)
        kept("KY-1394 北線", findStreet(7, 12067, 3173, 12072), {}, 6)
        kept("KY-1394 南線", findStreet(7, 12067, 3173, 12062), {}, 6)
        kept("KY-841 北線", findStreet(6, 12940, 3445), { 1, 2 }, 5)
        kept("KY-841 南線", findStreet(8, 12940.5, 3455), { 1, 2, 3 }, 7)
        -- ⑨ Lakeshore Pkwy 一條中線穿過 y6675–6687 的分隔島（島心 x5812–5816）；拆成兩條繞島車道線。
        both("Lakeshore Pkwy 分隔島", 5814, 6600, 5790, 6714.5, function(r)
            local x, n = crossAt(r, "y", 6680.5)
            assert(n == 1 and ((x >= 5807 and x < 5811) or (x >= 5818 and x < 5822)),
                "Lakeshore Pkwy：y=6680.5 交點在車道、不穿分隔島，實得 " .. tostring(x))
        end)
        do
            local r = mod.findRoute(g, 5814, 6600, 5790, 6714.5, 5809, 6680, 2, 12)
            assertRouteMetadata(r, "Lakeshore Pkwy 東側車道")
            local x = crossAt(r, "y", 6680.5)
            assert(r.avoidPenalty == 0 and x >= 5818 and x < 5822,
                "Lakeshore Pkwy：西側車道被避讓時改走東側車道，實得 " .. tostring(x))
        end
        kept("Lakeshore Pkwy", findStreet(20, 5659.5, 6764.5), { 8 }, 19)
        -- ⑩ Flower Road 南段是 worldmap trail（草地走廊、幾何已在中線），只修段面：y5342 以南記 dirt。
        both("Flower Road 南段", 14145.5, 5200, 14104, 5600, function(r)
            local trail = 0
            for i = 1, #r.segSurface do
                local mx, my = (r.pts[i * 2 - 1] + r.pts[i * 2 + 1]) / 2, (r.pts[i * 2] + r.pts[i * 2 + 2]) / 2
                if mx == 14145.5 and my > 5342 and my < 5383.5 or my == 5383.5 then
                    assert(r.segSurface[i] == "dirt", "Flower Road：草地小徑段記 dirt")
                    trail = trail + 1
                elseif mx == 14145.5 and my < 5342 then
                    assert(r.segSurface[i] == "gravel", "Flower Road：北段碎石仍記 gravel")
                end
            end
            assert(trail >= 2, "Flower Road：路線經過草地小徑段")
        end)
        kept("Flower Road", findStreet(4, 14145.5, 5005.5), { 1 }, 3)
        -- 2026-10-17 AutoDrive 正式服復盤 R1–R3（route_faults＋pinned raster＋原版 topdown）。
        -- R1 Merino St 北端 (2205,14012)、Webster Road 東端 (2202,14012)、Ed St 起點 (2203.5,14010.5) 互不相接，
        -- 舊版代表點落在 Webster 東端、Merino 留 3 格短接線：Merino↔Ed St 走「西 3 格→折回東北」153° 反折。
        -- Ed St 段0 改從 Merino 北端出發後，三條路共用 (2205,14012) 一個節點。
        for _, c in ipairs({ { 2205, 14200, 2295, 13966 }, { 2100, 14012, 2295, 13966 }, { 2205, 14200, 2100, 14012 } }) do
            both("Merino／Webster／Ed St 路口", c[1], c[2], c[3], c[4], function(r)
                local inner = innerPoints(r, 2190, 14000, 2220, 14025)
                assert(#inner == 1 and inner[1][1] == 2205 and inner[1][2] == 14012,
                    "Merino／Webster／Ed St：路口內唯一頂點是 (2205,14012)，不經 Webster 端點與 3 格短接線")
            end)
        end
        kept("Ed St", findStreet(5, 2203.5, 14010.5), { 1 }, 4)
        kept("Merino St", findStreet(2, 2205, 14012), {}, 1)
        kept("Webster Road", findStreet(10, 1893, 14194), {}, 9)
        -- R2 Long Branch Road (4755.5,5753)→(4733,5753)→(4712,5774) 直角加 45° 斜切離碎石帶 4–6 格；
        -- 碎石帶 y5747 以南是 2:1 斜帶（逐列 y5760 x4730–4741、y5767 x4716–4727）。
        both("Long Branch Road 5750 彎", 4842.5, 5680, 4628, 5807, function(r)
            for _, band in ipairs({ { "y", 5760.5, 4730, 4742 }, { "y", 5767.5, 4716, 4728 }, { "y", 5745.5, 4759, 4767 } }) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1 and v >= band[3] and v < band[4],
                    "Long Branch Road 5750 彎：" .. band[1] .. "=" .. band[2] .. " 交點需在碎石帶，實得 " .. tostring(v))
            end
            assert(not hasPoint(r, 4755.5, 5753) and not hasPoint(r, 4733, 5753),
                "Long Branch Road 5750 彎：路線不再經過舊角點")
        end)
        -- 1114 Long Branch Road (4942,5643)→(4923,5662)→(4902,5662)→(4884,5680) 階梯形離碎石帶最多 7.6 格；
        -- 碎石帶是 2:1 直斜帶（逐列寬 12、中點 x＝4939−2×(y−5645)），西接水平帶 y5678–5681。
        both("Long Branch Road 5660 斜帶", 5000, 5643, 4809, 5714, function(r)
            for _, band in ipairs({ { "y", 5655.5, 4913, 4925 }, { "y", 5665.5, 4893, 4905 },
                { "y", 5672.5, 4879, 4891 }, { "x", 4860.5, 5678, 5682 } }) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1 and v >= band[3] and v < band[4],
                    "Long Branch Road 5660 斜帶：" .. band[1] .. "=" .. band[2] .. " 交點需在碎石帶，實得 " .. tostring(v))
            end
            assert(not hasPoint(r, 4923, 5662) and not hasPoint(r, 4902, 5662) and not hasPoint(r, 4884, 5680),
                "Long Branch Road 5660 斜帶：路線不再經過舊角點")
        end)
        -- 1114 Long Branch Road 轉角頂點 (4385.5,5838) 在碎石帶外側尖端外 0.5 格；改成兩個 22.5° 折點走內側。
        both("Long Branch Road 4385 轉角", 4444, 5823, 4298.5, 5799, function(r)
            -- y=5836.5 會同時切到東側段30 的斜線，不能用；改看折點之間的 x 截面與斜帶
            for _, band in ipairs({ { "x", 4387.5, 5835, 5839 }, { "y", 5820.5, 4365, 4370 } }) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1 and v >= band[3] and v < band[4],
                    "Long Branch Road 4385 轉角：" .. band[1] .. "=" .. band[2] .. " 交點需在碎石帶，實得 " .. tostring(v))
            end
            assert(not hasPoint(r, 4385.5, 5838), "Long Branch Road 4385 轉角：路線不再經過舊角點 (4385.5,5838)")
            assert(hasPoint(r, 4390, 5838) and hasPoint(r, 4381.5, 5834.5), "Long Branch Road 4385 轉角：走兩個內側折點")
        end)
        for node = 1, g.nodeCount do
            local x, y = g.nx[node], g.ny[node]
            if (x > 4845 and x < 4940 and y > 5644 and y < 5682) or (x > 4350 and x < 4425 and y > 5802 and y < 5842) then
                local deg, e = 0, g.adjHead[node]
                while e ~= 0 do deg, e = deg + 1, g.adjNext[e] end
                assert(deg ~= 1, ("Long Branch Road 1114：修補框內不得有懸空節點 (%.1f,%.1f)"):format(x, y))
            end
        end
        -- 1114b 全圖離路掃描（中線連續 ≥4 格不在鋪面／碎石上、12 格內有路帶）找到的四處，使用者在審核頁 minimap-roadscan-1114 同意修。
        local function onBand(label, r, list, old)
            for _, band in ipairs(list) do
                local v, n = crossAt(r, band[1], band[2])
                assert(n == 1 and v >= band[3] and v < band[4],
                    label .. "：" .. band[1] .. "=" .. band[2] .. " 交點需在路帶，實得 " .. tostring(v) .. " n=" .. tostring(n))
            end
            for _, o in ipairs(old) do
                assert(not hasPoint(r, o[1], o[2]), label .. "：路線不再經過舊角點 " .. o[1] .. "," .. o[2])
            end
        end
        -- Stepdown Road：官方平走 19.5 格再 45°，碎石帶是 2:1 直斜帶（逐列寬 14、中點 x＝4085＋2×(y−5764)）。
        both("Stepdown Road", 3984.5, 5728, 4233.5, 5829, function(r)
            onBand("Stepdown Road", r, { { "y", 5770.5, 4090, 4104 }, { "y", 5778.5, 4106, 4120 }, { "x", 4160.5, 5784, 5790 } },
                { { 4081, 5764 }, { 4100.5, 5764 }, { 4125, 5787 } })
        end)
        kept("Stepdown Road", findStreet(10, 3806, 5715), { 5, 6, 7, 8 }, 9)
        -- Nailcut Road：官方直–45°–直，碎石帶中段是 1:2 斜帶（x＝8522−(y−9830.5)/2、逐列寬 8）。
        both("Nailcut Road", 8525.5, 9793, 8480, 10018, function(r)
            onBand("Nailcut Road", r, { { "y", 9830.5, 8518, 8526 }, { "y", 9860.5, 8503, 8511 }, { "y", 9884.5, 8491, 8499 } },
                { { 8525.5, 9839.5 }, { 8492, 9873.5 } })
        end)
        kept("Nailcut Road", findStreet(7, 8525.5, 9793), { 1, 2, 3 }, 6)
        -- Locust Road：官方直角 (10557,7221.5)→(10556.5,7190) 穿泥地，實際是斜彎；新線東端 T 接在保留的段 0 中間。
        both("Locust Road", 10650, 7221.5, 10510, 7190.5, function(r)
            onBand("Locust Road", r, { { "y", 7204.5, 10559, 10566 }, { "y", 7210.5, 10564, 10571 }, { "x", 10540.5, 7188, 7193 } },
                { { 10557, 7221.5 }, { 10556.5, 7190 } })
        end)
        kept("Locust Road", findStreet(4, 10698, 7221.5), { 2, 3 }, 3)
        -- Carlow Road：官方 45° 斜線 x−y＝3671 在鋪面帶（中線 x−y＝3666.5、逐列寬 6）東北緣外，連續 30 格。
        both("Carlow Road", 10720, 7097, 10850, 7127, function(r)
            onBand("Carlow Road", r, { { "y", 7110.5, 10774, 10780 }, { "y", 7116.5, 10780, 10786 }, { "x", 10740.5, 7095, 7099 } },
                { { 10768, 7097 } })
        end)
        kept("Carlow Road", findStreet(4, 10708, 7097), { 1, 2 }, 3)
        -- Flower Road 東西段：官方線 y5694.5 在碎石帶（x14105–14158 是 y5687–5693）南緣外，x14160–14190 帶往南偏到 y5694–5697。
        both("Flower Road", 14104, 5600, 14300, 5697, function(r)
            onBand("Flower Road", r, { { "x", 14130.5, 5687, 5694 }, { "x", 14170.5, 5691, 5695 }, { "x", 14250.5, 5694, 5699 } },
                { { 14104, 5694.5 } })
        end)
        kept("Flower Road", findStreet(3, 14104, 5422), { 2 }, 2)
        -- 四處修補框內不得留懸空節點；Locust 段 0 西端 (10557,7221.5) 的 12.5 格短岔是真路面，框的下緣 y7218 排除它。
        for node = 1, g.nodeCount do
            local x, y = g.nx[node], g.ny[node]
            if (x > 4060 and x < 4185 and y > 5745 and y < 5790) or (x > 8488 and x < 8530 and y > 9826 and y < 9888)
                or (x > 10505 and x < 10568 and y > 7186 and y < 7218) or (x > 10712 and x < 10795 and y > 7090 and y < 7124) then
                local deg, e = 0, g.adjHead[node]
                while e ~= 0 do deg, e = deg + 1, g.adjNext[e] end
                assert(deg ~= 1, ("離路掃描 1114b：修補框內不得有懸空節點 (%.1f,%.1f)"):format(x, y))
            end
        end
        -- 1231 Yellow St／Sycamore Court Loop／Sheriff St 的 Z 字路口（卡 #897）：分隔島的樹在 y=3331.6、x≤13019.6，
        -- 舊線 (13034,3328)→(13034,3331.5) 直角轉進分隔島；北、東兩側改走斜線到 (13026,3331.5)，南側弧線不變。
        for _, c in ipairs({ { "Yellow St↔Sheriff St", 13046.5, 3195 }, { "東側 Sheriff St↔Sheriff St", 13100, 3331.5 } }) do
            both(c[1], c[2], c[3], 12940, 3331.5, function(r)
                onBand(c[1], r, { { "x", 13032.5, 3328, 3329 }, { "x", 13029, 3330, 3331 } }, { { 13034, 3331.5 }, { 13031, 3331.5 } })
                assert(hasPoint(r, 13034, 3328) and hasPoint(r, 13026, 3331.5), c[1] .. "：走斜線兩端")
                for i = 1, #r.segWidth do
                    local mx = (r.pts[i * 2 - 1] + r.pts[i * 2 + 1]) / 2
                    if mx > 13026 and mx < 13034 then assert(r.segWidth[i] == 5, c[1] .. "：斜線路寬 5") end
                end
            end)
        end
        -- 南側弧線不可被斜線吸走：點只多共線的 13031／13026，長度、弧線與修補前相同。
        both("南側弧線↔Sheriff St", 13047, 3400, 12940, 3331.5, function(r)
            assert(hasPoint(r, 13034, 3331.5) and hasPoint(r, 13043.5, 3344.5), "南側弧線↔Sheriff St：照走原弧線")
            assert(#innerPoints(r, 13026.5, 3327, 13033.5, 3331.4) == 0, "南側弧線↔Sheriff St：不拐上斜線")
            for i = 1, #r.segWidth do -- 短接要和 Sheriff St 一樣寬 9：寫成 5 會改掉靠右量，這個方向變慢
                local mx = (r.pts[i * 2 - 1] + r.pts[i * 2 + 1]) / 2
                if mx > 13026 and mx < 13034 and r.pts[i * 2] == 3331.5 and r.pts[i * 2 + 2] == 3331.5 then
                    assert(r.segWidth[i] == 9, "南側弧線↔Sheriff St：短接路寬 9")
                end
            end
            assert(math.abs(r.len - (23.5 + 32 + 3.5 + math.sqrt(9.5 ^ 2 + 13 ^ 2) + 94)) < 1e-3,
                "南側弧線↔Sheriff St：長度與修補前相同，實得 " .. tostring(r.len))
        end)
        both("Yellow St↔南側", 13046.5, 3195, 13047, 3400, function(r)
            assert(hasPoint(r, 13034, 3328) and hasPoint(r, 13034, 3331.5) and hasPoint(r, 13043.5, 3344.5),
                "Yellow St↔南側：照走原本的短臂與弧線")
        end)
        for node = 1, g.nodeCount do
            local x, y = g.nx[node], g.ny[node]
            if x > 13020 and x < 13060 and y > 3318 and y < 3346 then
                local deg, e = 0, g.adjHead[node]
                while e ~= 0 do deg, e = deg + 1, g.adjNext[e] end
                assert(deg ~= 1, ("Sheriff St Z 字路口：修補框內不得有懸空節點 (%.1f,%.1f)"):format(x, y))
            end
        end
        kept("Sheriff St", findStreet(2, 12940, 3331.5), {}, 1)
        kept("Sycamore Court Loop", findStreet(9, 13034, 3336), {}, 8)
        -- R3 Mayo St／Leitrim St 西端是死巷：x12308 有整排籬笆，舊版西端 T 吸附到 3rd St、接線穿籬笆。
        -- 籬笆帶 x12305–12309、y1815–1868 不得有任何圖邊橫越；3rd St 與兩街之間只能繞東端。
        for node = 1, g.nodeCount do
            local e = g.adjHead[node]
            while e ~= 0 do
                local m = g.adjTo[e]
                local lo, hi = math.min(g.nx[node], g.nx[m]), math.max(g.nx[node], g.nx[m])
                local y0, y1 = g.ny[node], g.ny[m]
                assert(not (lo < 12305 and hi > 12309 and math.max(y0, y1) > 1815 and math.min(y0, y1) < 1868),
                    ("Mayo／Leitrim：圖邊 (%s,%s)→(%s,%s) 穿過 x12308 籬笆"):format(g.nx[node], y0, g.nx[m], y1))
                e = g.adjNext[e]
            end
        end
        for _, c in ipairs({ { 12300, 1700, 12340, 1829.5 }, { 12340, 1857, 12300, 1950 } }) do
            both("3rd St↔Mayo／Leitrim", c[1], c[2], c[3], c[4], function(r)
                for i = 1, #r.pts - 2, 2 do
                    local x0, y0, x1, y1 = r.pts[i], r.pts[i + 1], r.pts[i + 2], r.pts[i + 3]
                    assert(not (math.min(x0, x1) < 12307 and math.max(x0, x1) >= 12307
                        and math.max(y0, y1) > 1815 and math.min(y0, y1) < 1868),
                        "3rd St↔Mayo／Leitrim：路線不穿 x12308 籬笆、改由東端接入")
                end
            end)
        end
        for _, c in ipairs({ { 2, 12388, 1829.5, "Mayo St" }, { 2, 12388, 1857, "Leitrim St" } }) do
            local old = findStreet(c[1], c[2], c[3])
            assert(old and old.segRemoved[1] and not mod.streetSearchable(old),
                c[4] .. "：唯一官方段由人工線取代（搜尋由同名人工線接手）")
        end
        -- 帶名接手：整條被取代的官方街（Fiddler's Trail、Trail Link Road 全圖都只有一段官方段）由人工線以
        -- 官方原名接手搜尋。索引走 production streetIndexAnchor（與遊戲內同一 winnerOf），錨點落在人工線起點。
        local function patchStreetNamed(list, original)
            local hit
            for i = patch.geometryCount + 1, #list do
                local st = list[i]
                if (st.originalName or st.name) == original then
                    assert(not hit, original .. "：只有一條人工線帶這個名字")
                    hit = st
                end
            end
            return hit
        end
        local wof = function(_, _, src) return src end
        for _, c in ipairs({ { "Fiddler's Trail", 8343, 12325 }, { "Trail Link Road", 1430, 6891.5 },
            { "Mayo St", 12388, 1829.5 }, { "Leitrim St", 12388, 1857 } }) do
            local st = patchStreetNamed(streets, c[1])
            assert(st and st.searchable == true and mod.streetSearchable(st), c[1] .. "：人工線可搜尋")
            local ax, ay = mod.streetIndexAnchor(st, wof, {})
            assert(ax == c[2] and ay == c[3],
                ("%s：索引錨點落在人工線起點 (%s,%s)，實得 (%s,%s)"):format(c[1], c[2], c[3], tostring(ax), tostring(ay)))
        end
        -- 翻譯：與抽取同一規則——displayName(原名, 官方目錄) 給顯示名、原名留 originalName（英文查得到）；
        -- 字典沒有這條（回 nil／空字串）就照原名顯示。用同一份生成檔重套一次驗證。
        local function officialCopy()
            local list = {}
            for member in pairs(patch.geometrySet) do
                local geometry, widthQ = member:match("^(.-)|w:(%-?%d+)$")
                local pts, field = {}, 0
                for token in geometry:gmatch("[^:]+") do
                    field = field + 1
                    if field > 1 then pts[#pts + 1] = tonumber(token) / 2 end
                end
                list[#list + 1] = { name = "x", src = patch.targetSrc, width = tonumber(widthQ) / 2, pts = pts }
            end
            return list
        end
        local dirs = {}
        local translated = officialCopy()
        local okT, stateT = mod.applyRoadPatches(translated, patch, nil, function(original, dir)
            dirs[#dirs + 1] = dir
            if original == "Trail Link Road" then return nil end
            return "譯·" .. original
        end)
        assert(okT and stateT == "applied", "帶名接手：附翻譯重套成功")
        assert(#dirs == 4, "帶名接手：只對帶名人工線查翻譯（4 條）")
        for _, dir in ipairs(dirs) do assert(dir == patch.targetSrc, "帶名接手：翻譯目錄是官方容器") end
        local fid = patchStreetNamed(translated, "Fiddler's Trail")
        assert(fid.name == "譯·Fiddler's Trail" and fid.originalName == "Fiddler's Trail",
            "帶名接手：顯示譯名、原名留 originalName")
        local link = patchStreetNamed(translated, "Trail Link Road")
        assert(link.name == "Trail Link Road" and link.originalName == nil,
            "帶名接手：字典沒有就照原名顯示")
        local mayo, leitrim = patchStreetNamed(translated, "Mayo St"), patchStreetNamed(translated, "Leitrim St")
        assert(mayo.name == "譯·Mayo St" and leitrim.name == "譯·Leitrim St", "帶名接手：Mayo／Leitrim 顯示譯名")
        for i = patch.geometryCount + 1, #translated do
            local st = translated[i]
            assert(st == fid or st == link or st == mayo or st == leitrim
                or (st.name == "" and not mod.streetSearchable(st)),
                "帶名接手：其他人工線維持無名、不可搜尋")
        end
    end
    -- Bank Road (10662,9696) L 角修正（2026-09-02）：官方 polyline 把 y 9686→9698 的
    -- 斜向過渡畫成 L 角，頂點 (10662.5,9695.5) 落在真路面西緣外 2.3 格（worldmap.xml
    -- highway 多邊形西緣 (10660,9686)→(10666,9698)），導航線斜穿院子、自駕三短臂角
    -- 全部退化爬行。patch 移除官方段 0-2、以三點折線取代；沿 Bank Road 南北向路線
    -- 必須走斜段，且不得再經過 L 角的兩個舊頂點。
    do
        local g = officialBuilder.graph
        local r = mod.findRoute(g, 10662.5, 9640, 10668.5, 9725)
        assertRouteMetadata(r, "Bank Road 北→南")
        local sawDiag, sawOldL = false, false
        for i = 1, #r.pts, 2 do
            local x, y = r.pts[i], r.pts[i + 1]
            if math.abs(x - 10662.5) < 0.6 and math.abs(y - 9686) < 0.6 then sawDiag = true end
            if math.abs(y - 9695.5) < 0.3 and (math.abs(x - 10662.5) < 0.3 or math.abs(x - 10666.5) < 0.3) then
                sawOldL = true
            end
        end
        assert(sawDiag, "Bank Road：路線經過斜段起點 (10662.5,9686)")
        assert(not sawOldL, "Bank Road：路線不再經過 L 角舊頂點（y=9695.5）")
        assert(r.len > 85 and r.len < 90,
            "Bank Road：路線長 ≈ 85+斜段（實得 " .. tostring(r.len) .. "）")
        -- 官方段 3 保留＝街道搜尋仍找得到 Bank Road（manual add 的 searchable 強制 false）
        local bank
        for i = 1, patch.geometryCount do
            local pts = streets[i].pts
            if #pts == 10 and pts[1] == 10662.5 and pts[2] == 9631 then bank = streets[i] end
        end
        assert(bank and bank.segRemoved[1] and bank.segRemoved[2] and bank.segRemoved[3]
            and not bank.segRemoved[4], "Bank Road：官方段 0-2 移除、段 3 保留")
        assert(mod.streetSearchable(bank), "Bank Road：保留段讓街道仍可搜尋")
    end
    -- Hog Wallow Road 北端缺段（2026-09-03 玩家回報 x4490 y10650）：官方 polyline 止於
    -- (4483,10744)，鋪面實際續北 94 格再切角轉東 81 格接 KY-60。patch 補 182.6 格連線後，
    -- Hog Wallow 南側→KY-60 北側的路線必須經過切角頂點、長度貼近直達（未補前只能
    -- 沿 Hog Wallow 南下 2800 格繞行或 noroad）。
    do
        local g = officialBuilder.graph
        local r = mod.findRoute(g, 4483, 10800, 4540, 10583)
        assertRouteMetadata(r, "Hog Wallow–KY-60 缺段")
        local sawCorner = false
        for i = 1, #r.pts, 2 do
            if math.abs(r.pts[i] - 4490.5) < 1e-6 and math.abs(r.pts[i + 1] - 10645.5) < 1e-6 then
                sawCorner = true
            end
        end
        assert(sawCorner, "Hog Wallow–KY-60：路線經過切角頂點 (4490.5,10645.5)")
        assert(r.len > 300 and r.len < 320,
            "Hog Wallow–KY-60：路線長 ≈ 56+182.6+70.4（實得 " .. tostring(r.len) .. "）")
    end
    -- Crooked Eye Road 北端角（2026-09-06 交叉驗證）：官方 polyline 的頂點
    -- (7397.5,10442.5) 落在 tertiary 多邊形西外 3.5 格、raster 全 dirt-candidate；
    -- 真礫石路是往東北的圓角。patch 移除官方段 2-3、以 6 點折線取代；東西向→南向
    -- 路線必須走圓角頂點，且不得再經過舊直角頂點。
    do
        local g = officialBuilder.graph
        local r = mod.findRoute(g, 7700, 10400.5, 7397.5, 10700)
        assertRouteMetadata(r, "Crooked Eye Road 北端角")
        local sawRound, sawOldCorner = false, false
        for i = 1, #r.pts, 2 do
            local x, y = r.pts[i], r.pts[i + 1]
            if math.abs(x - 7400.5) < 1e-6 and math.abs(y - 10448.5) < 1e-6 then sawRound = true end
            if math.abs(x - 7397.5) < 1e-6 and math.abs(y - 10442.5) < 1e-6 then sawOldCorner = true end
        end
        assert(sawRound, "Crooked Eye Road：路線經過圓角頂點 (7400.5,10448.5)")
        assert(not sawOldCorner, "Crooked Eye Road：路線不再經過舊直角頂點 (7397.5,10442.5)")
        local crooked
        for i = 1, patch.geometryCount do
            local pts = streets[i].pts
            if #pts == 10 and pts[1] == 7796 and pts[2] == 10400.5 then crooked = streets[i] end
        end
        assert(crooked and not crooked.segRemoved[1] and not crooked.segRemoved[2]
            and crooked.segRemoved[3] and crooked.segRemoved[4],
            "Crooked Eye Road：官方段 2-3 移除、段 0-1 保留")
        assert(mod.streetSearchable(crooked), "Crooked Eye Road：保留段讓街道仍可搜尋")
    end
    -- West Maple St 雙轉角（2026-09-06 交叉驗證）：官方兩個直角頂點 (6014,6638)、
    -- (6014,6698) 落在 tertiary 多邊形外 4.95／1.41 格，真鋪面是兩段圓角。patch 移除
    -- 官方段 0-2、以 9 點折線取代；西→東路線必須走圓角，且不得再經過兩個舊直角頂點。
    do
        local g = officialBuilder.graph
        local r = mod.findRoute(g, 5900, 6638, 6200, 6698.5)
        assertRouteMetadata(r, "West Maple St 雙轉角")
        local sawRound, sawOldCorner = false, false
        for i = 1, #r.pts, 2 do
            local x, y = r.pts[i], r.pts[i + 1]
            if math.abs(x - 6014) < 1e-6 and math.abs(y - 6650.5) < 1e-6 then sawRound = true end
            if math.abs(x - 6014) < 1e-6
                and (math.abs(y - 6638) < 1e-6 or math.abs(y - 6698) < 1e-6) then
                sawOldCorner = true
            end
        end
        assert(sawRound, "West Maple St：路線經過圓角頂點 (6014,6650.5)")
        assert(not sawOldCorner, "West Maple St：路線不再經過舊直角頂點 (6014,6638)/(6014,6698)")
        local maple
        for i = 1, patch.geometryCount do
            local pts = streets[i].pts
            if #pts == 10 and pts[1] == 5818 and pts[2] == 6638 then maple = streets[i] end
        end
        assert(maple and maple.segRemoved[1] and maple.segRemoved[2] and maple.segRemoved[3]
            and not maple.segRemoved[4], "West Maple St：官方段 0-2 移除、段 3 保留")
        assert(mod.streetSearchable(maple), "West Maple St：保留段讓街道仍可搜尋")
    end
    -- 短缺段不能變成跨區繞行；東西向都要連通，使用完整官方圖與生成補丁。
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({
            {10490, 9737, 10620, 9737}, {10620, 9737, 10490, 9737},
        }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Old Mill 雙向接線")
            assert(r.len <= 135, "Old Mill 缺段不得繞行三公里")
        end
        local r = mod.findRoute(g, 10561, 9734, 10521, 9737, nil, nil, nil, 12)
        assertRouteMetadata(r, "Old Mill 路面起錨")
        assert(r.len <= 45 and r.snapDist <= 4, "缺段中途起步應接上車旁道路")
    end
    do
        local g = officialBuilder.graph
        for _, ends in ipairs({
            {10857.5, 10400, 10879, 10306.5},
            {10879, 10306.5, 10857.5, 10400},
            {10830, 10303, 10857.5, 10330},
        }) do
            local r = mod.findRoute(g, ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
            assertRouteMetadata(r, "Old Loop／Barn Way 接線")
            assert(r.len < 140, "修補路口後主路及岔路仍直接連通")
            local sawCurve = false
            for i = 1, #r.pts, 2 do
                local x, y = r.pts[i], r.pts[i + 1]
                if x > 10859 and x < 10876 and y > 10308 and y < 10318 then sawCurve = true end
                assert(not (x < 10859 and y > 10304.5 and y < 10311),
                    "路線不得重回 Old Loop 草地島舊折點")
            end
            assert(sawCurve, "路線沿新鋪面彎道通過")
        end
    end
    -- 不能只驗到補丁端點；穿過 Old Loop／Barn 接縫的主路不得繞回支路。
    for _, ends in ipairs({
        {10857.5, 10400, 10891.5, 10260},
        {10891.5, 10260, 10857.5, 10400},
    }) do
        local r = mod.findRoute(officialBuilder.graph,
            ends[1], ends[2], ends[3], ends[4], nil, nil, nil, 12)
        assertRouteMetadata(r, "Old Loop 接縫雙向穿越")
        for i = 3, #r.pts - 2, 2 do
            local x, y = r.pts[i], r.pts[i + 1]
            if x > 10850 and x < 10905 and y > 10290 and y < 10335 then
                local ax, ay = x - r.pts[i - 2], y - r.pts[i - 1]
                local bx, by = r.pts[i + 2] - x, r.pts[i + 3] - y
                assert(ax * bx + ay * by >= -1e-6,
                    "Old Loop 主路穿越接縫不得產生超過90度的折返")
            end
        end
    end
end

--------------------------------------------------------------------------------
-- 十八、approach 權重（2026-09-02 AutoDrive 實爆回歸）：Carpenter Test Road 縮比
-- fixture——目標離支路 3 格、離幹道 64 格，幹道上直達 45 格 vs 繞路口 270 格。
-- 徒步 ×3：幹道勝（越野 64 格算捷徑）；車上 ×12：必須走正規路線到支路（車過不了
-- 樹林，選幹道＝把玩家丟在 64 格外拒啟動）。缺省＝3（v1-v3 語意不變）。
--------------------------------------------------------------------------------
do
    local g = buildAll({
        { name = "Dixie", src = "M", width = 14, pts = { 10592, 8858, 10592, 11197, 10592, 14251 } },
        { name = "KY-60", src = "M", width = 15, pts = { 6000, 11204.5, 12900, 11204.5 } },
        { name = "Carpenter", src = "M", width = 8, pts = { 10525, 9274, 10525, 11197 } },
    }, nil)
    local foot = mod.findRoute(g, 10593, 11125, 10528, 11080)
    assert(foot and #foot.pts == 4 and foot.pts[3] == 10592,
        "approach 權重：徒步（缺省 ×3）取幹道直達＋越野 64 格")
    local car = mod.findRoute(g, 10593, 11125, 10528, 11080, nil, nil, nil, 12)
    assert(car and car.pts[#car.pts - 1] == 10525 and car.len > 250,
        "approach 權重：車上 ×12 走 Dixie→KY-60→Carpenter（len=" .. tostring(car and car.len) .. "）")
    assert(car.snapDist < 2, "approach 權重：車上路線起點就在車旁")
end

--------------------------------------------------------------------------------
-- 十八之二、開車時守住車道（issue #2）：分隔道路的來回車道隔 10 格，只有遠端的開口相通。點在路面上時從那條路
-- 出發或抵達，不越野接到對向；徒步、帶避讓圈的改道照舊。守住後走不通（不同塊）才照舊；路外那端不得因此接到 20 格外。
--------------------------------------------------------------------------------
do
    local function car(g, sx, sy, tx, ty, ax, ay, ar, extra)
        return mod.findRoute(g, sx, sy, tx, ty, ax, ay, ar, 12, extra)
    end
    local function ends(r, sx, sy, ex, ey, len, label)
        assertRouteMetadata(r, label)
        assert(math.abs(r.sx - sx) < 1e-6 and math.abs(r.sy - sy) < 1e-6
            and math.abs(r.ex - ex) < 1e-6 and math.abs(r.ey - ey) < 1e-6 and math.abs(r.len - len) < 1e-6,
            ("%s：應為 (%g,%g)→(%g,%g) len %g，實得 (%g,%g)→(%g,%g) len %g"):format(
                label, sx, sy, ex, ey, len, r.sx, r.sy, r.ex, r.ey, r.len))
    end
    local north = { name = "North", src = "M", width = 4, pts = { 0, 0, 500, 0 } }
    local south = { name = "South", src = "M", width = 4, pts = { 0, 10, 500, 10 } }
    local gap = { name = "Gap", src = "M", width = 4, pts = { 500, 0, 500, 10 } }
    local g = buildAll({ north, south, gap }, nil)
    ends(car(g, 50, 0, 150, 10), 50, 0, 150, 10, 810, "守住車道：終點在對向")
    ends(car(g, 150, 10, 50, 0), 150, 10, 50, 0, 810, "守住車道：反向")
    ends(car(g, 50, 0, 50, 10), 50, 0, 50, 10, 910, "守住車道：正對面不得回零長度")
    -- 只有一端在路面上：那一端守住，路外那端照舊取最便宜的
    ends(car(g, 50, 10, 150, -3), 50, 10, 150, 10, 100, "守住車道：只有起點在路面上")
    ends(car(g, 150, -3, 50, 10), 150, 10, 50, 10, 100, "守住車道：只有終點在路面上")
    ends(car(g, 50, 0, 150, 5), 50, 0, 150, 0, 100, "守住車道：終點在分隔帶上，不剪")
    -- 照舊的範圍
    ends(route(g, 50, 0, 150, 10), 50, 0, 150, 0, 100, "守住車道：徒步（缺省權重）照舊")
    ends(mod.findRoute(g, 50, 0, 150, 10, nil, nil, nil, 3), 50, 0, 150, 0, 100, "守住車道：徒步照舊")
    ends(car(g, 50, 0, 150, 10, 300, 0, 40), 50, 0, 150, 0, 100, "守住車道：改道照舊")
    ends(car(g, 50, 0, 150, 10, nil, nil, nil, { 300, 0, 40 }), 50, 0, 150, 0, 100,
        "守住車道：只有額外避讓圈的改道照舊")
    -- 對向車道從 x=90 才開始：守住 (120,10) 時，路外的 (50,-3) 直接接 42 格外的對向車道比較省，仍要接身邊的路繞過去
    local late = buildAll({ north, gap, { name = "South", src = "M", width = 4, pts = { 90, 10, 500, 10 } } }, nil)
    ends(car(late, 50, -3, 120, 10), 50, 0, 120, 10, 840, "守住車道：不把路外的起點推到 20 格外")
    ends(car(late, 120, 10, 50, -3), 120, 10, 50, 0, 840, "守住車道：不把路外的終點推到 20 格外")
    ends(car(late, 80, -3, 90, 10), 80, 0, 90, 10, 840, "守住車道：路外的起點不得接到終點那一點變成零長度")
    ends(car(late, 90, 10, 80, -3), 90, 10, 80, 0, 840, "守住車道：路外的終點不得接到起點那一點變成零長度")
    -- 平行車道：在起點跨（接 23 格外）和在終點跨一樣貴，不得因此改接 23 格外
    ends(car(g, 50, -13, 120, 10), 50, 0, 120, 10, 840, "守住車道：一樣貴時路外的起點仍接 20 格內")
    -- 路外那端本來就接 20 格外的路（身邊 18 格那條要多繞 744 格）：和守車道無關，照舊
    local side = buildAll({ north, { name = "Near", src = "M", width = 4, pts = { 100, 44, 500, 44 } },
        { name = "Gap", src = "M", width = 4, pts = { 500, 0, 500, 44 } } }, nil)
    ends(car(side, 50, 0, 150, 26), 50, 0, 150, 0, 100, "守住車道：路外的終點照舊接 26 格外的路")
    ends(car(side, 150, 26, 50, 0), 150, 0, 50, 0, 100, "守住車道：路外的起點照舊接 26 格外的路")
    -- 身邊 3 格那條是孤立的小路，換不換邊都得接 25 格外：守住車道
    local stub = buildAll({ north, south, gap, { name = "Stub", src = "M", width = 4, pts = { 0, -28, 100, -28 } } }, nil)
    ends(car(stub, 50, -25, 120, 10), 50, 0, 120, 10, 840, "守住車道：反正都要接 20 格外時仍守住")
    -- 不守車道會從 26 格外的路起步，只守車道又會停在離目標 44 格的地方：兩端都有 20 格內的走法就走它
    local loop = buildAll({ { name = "A", src = "M", width = 4, pts = { 0, 0, 400, 0 } },
        { name = "B", src = "M", width = 4, pts = { 24, 13, 380, 280 } },
        { name = "Link", src = "M", width = 4, pts = { 400, 0, 400, 280, 380, 280 } } }, nil)
    ends(car(loop, 50, 0, 57, 44), 50, 0, 60, 40, 1050, "守住車道：兩端都接 20 格內的走法優先")
    -- 守住車道會讓原本 3 格內、10 格內的那端改接 27、22 格外：照舊（後者是寬路，人在路面上但中線在 22 格外）
    local far = buildAll({ { name = "A", src = "M", width = 4, pts = { 0, 0, 500, 0 } },
        { name = "B", src = "M", width = 4, pts = { 0, 24, 500, 24 } } }, nil)
    ends(car(far, 50, -3, 120, 23), 50, 0, 120, 0, 70, "守住車道：起點不得從 3 格內改接 27 格外")
    ends(car(far, 120, 23, 50, -3), 120, 0, 50, 0, 70, "守住車道：終點不得從 3 格內改接 27 格外")
    local wide = buildAll({ { name = "A", src = "M", width = 2, pts = { 0, 0, 500, 0 } },
        { name = "Wide", src = "M", width = 46, pts = { 0, 32, 500, 32 } },
        { name = "Link", src = "M", width = 4, pts = { 500, 0, 500, 32 } } }, nil)
    ends(car(wide, 50, 10, 150, 0), 50, 0, 150, 0, 100, "守住車道：寬路的中線在 20 格外時照舊")
    ends(car(wide, 150, 0, 50, 10), 150, 0, 50, 0, 100, "守住車道：寬路的中線在 20 格外時照舊（反向）")
    -- 守住車道只剩零長度，或從 20.4 格外起步（都開不了）：照舊
    local ramp = buildAll({ { name = "H", src = "M", width = 12, pts = { -200, 0, 400, 0 } },
        { name = "Ramp", src = "M", width = 2, pts = { 6, 0, 6, -8, -100, -8, -100, -60 } } }, nil)
    ends(car(ramp, 0, 19.5, 0, -5), 0, 0, 0, -8, 20, "守住車道：守住就開不了時照舊")
    -- 人就在目標旁邊，不守車道本來就是零長度：不得為了湊出長度去繞開口
    ends(car(g, 50, -5, 50, 0), 50, 0, 50, 0, 0, "守住車道：已經在目標旁時照舊")
    -- 目標旁的路和這條不相通：不守車道本來就從 60 格外的路起步，也不得換成零長度
    local apart = buildAll({ { name = "A", src = "M", width = 6, pts = { 18, 0, 179, 0 } },
        { name = "B", src = "M", width = 12, pts = { 42, 60, 150, 60 } } }, nil)
    ends(car(apart, 42, 60, 14, -4), 42, 0, 18, 0, 24, "守住車道：都接不到 20 格內時不回零長度")
    -- 兩條車道不相通：照舊有路；原本的候選也不通＝開查詢時就收成無路
    local split = buildAll({ north, south,
        { name = "Far1", src = "M", width = 4, pts = { 5000, 0, 5500, 0 } },
        { name = "Far2", src = "M", width = 4, pts = { 5000, 10, 5500, 10 } } }, nil)
    ends(car(split, 50, 0, 150, 10), 50, 0, 150, 0, 100, "守住車道：不同塊時照舊")
    ends(car(split, 50, -11, 120, 9), 50, 0, 120, 0, 70, "守住車道：守住要接 21 格外、身邊的路又不通時照舊")
    local q = mod.routeQuery(split, 50, 0, 5050, 10, nil, nil, nil, 12)
    assert(q.done and q.route == nil and q.err == nil, "守住車道：兩組候選都不通＝當場無路")
    -- 每一輪各有完整的工作量上限：三輪合計超過一份上限時，結果要和不設限一樣。共用一份的話，原本有路的會變成無路，
    -- 或交出還沒和不守車道比過的路線（下面第二組第一輪的長度是 0）
    local tip = buildAll({ { name = "A", src = "M", width = 4, pts = { 0, 0, 500, 0 } },
        { name = "B", src = "M", width = 4, pts = { 90, 10, 500, 10 } },
        { name = "Link", src = "M", width = 4, pts = { 500, 0, 500, 10 } } }, nil)
    for _, c in ipairs({ { late, 50, -3, 120, 10 }, { tip, 80, -3, 90, 10 } }) do
        local function ask() return mod.routeQuery(c[1], c[2], c[3], c[4], c[5], nil, nil, nil, 12) end
        local whole, most, mark, round, done = ask(), 0, 0, 1, nil
        repeat -- 量每一輪各用多少
            done = mod.queryRun(whole, 1)
            local now = whole.side.old and 3 or whole.side.wide and 2 or 1
            if done or now ~= round then most, mark, round = math.max(most, whole.query.n - mark), whole.query.n, now end
        until done
        assert(round > 1 and whole.query.n > most and whole.route.len == 840, "守住車道：這一筆要找好幾輪")
        local newQuery = mod.newQuery
        mod.newQuery = function(g)
            local query = newQuery(g)
            query.limit = most
            return query
        end
        local tight = ask()
        mod.queryRun(tight, math.huge)
        mod.newQuery = newQuery
        assert(not tight.exhausted and tight.route and tight.route.len == 840, "守住車道：每一輪各有完整的上限")
    end

    -- 行進進度：寬路上靠著分隔帶停，折回來的對向那段比較近，還沒走的迴轉不得被當成走過
    local function follow(streets, sx, sy, tx, ty, segments)
        local r = car(buildAll(streets, nil), sx, sy, tx, ty)
        assert(#r.pts / 2 - 1 == segments, "行進進度：路線段數，實得 " .. #r.pts / 2 - 1)
        return function(x, y, from, idx, window)
            local d, got = mod.distToRoute(r, x, y, from, window)
            assert(got == idx, ("行進進度：(%g,%g) 從第 %d 段要在第 %d 段，實得 %d"):format(x, y, from, idx, got))
            return d
        end
    end
    local at = follow({ { name = "A", src = "M", width = 14, pts = { 0, 0, 250, 0 } },
        { name = "B", src = "M", width = 4, pts = { 0, 16, 250, 10 } },
        { name = "Link", src = "M", width = 4, pts = { 250, 0, 250, 10 } } }, 175, 7, 50, 15, 3)
    assert(math.abs(at(175, 7, 1, 1) - 7) < 1e-9, "行進進度：車沒動，距離照算到自己這條")
    at(175, 7, 1, 1, math.huge)              -- 背景算完整條找時也一樣
    at(173, 6.5, 1, 1) at(240, 6, 1, 1)      -- 倒車一點、開到開口前
    at(250, 5, 1, 2) at(200, 11, 2, 3)       -- 照順序過開口、上對向車道
    at(100, 14, 1, 3) at(200, 11, 3, 3)      -- 提早橫越分隔帶就跳過去，也不退回第一段
    at(100, 8, 1, 3)                         -- 離開自己這條的路面就照舊取近的
    -- 開口很寬、車停在開口旁：自己這條和開口都踩得到，留在近的那段（取到開口的話，下一次就接著跳到對向）
    for _, c in ipairs({ { 14, 243.3, 5.6 }, { 30, 236, 6 }, { 44, 229, 6 } }) do
        at = follow({ { name = "A", src = "M", width = 14, pts = { 0, 0, 250, 0 } },
            { name = "B", src = "M", width = 4, pts = { 0, 16, 250, 10 } },
            { name = "Link", src = "M", width = c[1], pts = { 250, 0, 250, 10 } } }, c[2], c[3], 50, 15, 3)
        at(c[2], c[3], 1, 1) at(c[2], c[3], 1, 1, math.huge)
    end
    -- 兩條路面重疊、兩邊都踩得到時分不出來，照舊取近的
    at = follow({ { name = "A", src = "M", width = 14, pts = { 0, 0, 250, 0 } },
        { name = "B", src = "M", width = 11, pts = { 0, 20, 250, 11 } },
        { name = "Link", src = "M", width = 4, pts = { 250, 0, 250, 11 } } }, 175, 0, 50, 18, 3)
    at(240, 6.9, 1, 3) at(175, 7, 1, 1)
    -- 轉角外側不在任何一段的垂足範圍，照樣算在路面上
    at = follow({ { name = "A", src = "M", width = 20, pts = { 0, 0, 100, 0, 200, -30 } },
        { name = "B", src = "M", width = 4, pts = { 0, 70, 20, 17, 102.5, 17, 205, -13.6 } },
        { name = "Link", src = "M", width = 4, pts = { 200, -30, 205, -13.6 } } }, 50, 9, 60, 17, 5)
    at(99, 9, 1, 1) at(101, 9, 1, 2) at(104, 8, 2, 2)
    -- 寬路接短窄路：直直開過段尾不算還在上一段，不得拉回去
    at = follow({ { name = "Wide", src = "M", width = 30, pts = { 0, 0, 100, 0 } },
        { name = "Narrow", src = "M", width = 4, pts = { 100, 0, 105, 0, 290, 0 } } }, 30, 0, 280, 0, 3)
    at(99, 0, 1, 1) at(104, 0, 1, 2) at(108, 0, 2, 3)
    assert(at(113, 0, 1, 3, math.huge) == 0 and at(113, 3, 1, 3, math.huge) == 3, "行進進度：整條找也不拉回")
    -- 從首段倒車退出起點：仍在首段（ensureRoute 靠這個重新接線），不得選到回程那條寬路
    at = follow({ { name = "A", src = "M", width = 4, pts = { 0, 0, 250, 0 } },
        { name = "B", src = "M", width = 24, pts = { 0, 24, 250, 8 } },
        { name = "Link", src = "M", width = 4, pts = { 250, 0, 250, 8 } } }, 175, 0, 50, 21, 3)
    at(167, 1.5, 1, 1)
end

--------------------------------------------------------------------------------
-- addon streetRepairs.noJunction（2026-10-26 德克丹 ND6／ND7）：列了的兩街不切交點、不互相吸附；
-- 沒列的照舊相通；舊資料（沒有欄位）逐點不變；對方沒有相符修正（repairIndex）就不生效。
-- 十字：A 東西 (0,0)-(100,0)，B 南北 (50,-50)-(50,50) 穿過 A；C 南端 (90,6) T 字吸附到 A；
-- D 接 B 北端與 C 北端（共用端點）。A→B 北端直走交點＝100，繞 C、D≈191。
--------------------------------------------------------------------------------
do
    local function fixture(aList, bList, bIndex, cIndex)
        return {
            { name = "A", src = "M", width = 8, pts = { 0, 0, 100, 0 }, repairIndex = 3, noJunction = aList },
            { name = "B", src = "M", width = 8, pts = { 50, -50, 50, 50 }, repairIndex = bIndex, noJunction = bList },
            { name = "C", src = "M", width = 8, pts = { 90, 6, 90, 60 }, repairIndex = cIndex },
            { name = "D", src = "M", width = 8, pts = { 50, 50, 90, 60 } },
        }
    end
    local function passes(r, x, y)
        for k = 1, #r.pts, 2 do
            if math.abs(r.pts[k] - x) < 0.01 and math.abs(r.pts[k + 1] - y) < 0.01 then return true end
        end
        return false
    end
    local plain = {
        { name = "A", src = "M", width = 8, pts = { 0, 0, 100, 0 } },
        { name = "B", src = "M", width = 8, pts = { 50, -50, 50, 50 } },
        { name = "C", src = "M", width = 8, pts = { 90, 6, 90, 60 } },
        { name = "D", src = "M", width = 8, pts = { 50, 50, 90, 60 } },
    }
    local base = route(buildAll(plain, nil, 7), 0, 0, 50, 50)
    assert(base and math.abs(base.len - 100) < 0.01 and passes(base, 50, 0), "noJunction 基準：十字直走交點")
    -- 舊資料：有 repairIndex、沒有 noJunction＝不配置、逐點相同
    local b0 = mod.newBuild(fixture(nil, nil, 7, 9), nil)
    assert(b0.noJunction == nil and b0.noJunctionMissing == 0, "noJunction：沒人列就不配置")
    local same0 = route(buildAll(fixture(nil, nil, 7, 9), nil, 7), 0, 0, 50, 50)
    assert(#same0.pts == #base.pts, "noJunction：舊資料路線點數不變")
    for k = 1, #base.pts do assert(same0.pts[k] == base.pts[k], "noJunction：舊資料路線逐點不變") end
    -- 交點不切：A 列 B（B 有相符修正）→ 不經 (50,0)，改繞 C、D；A–C 沒列照舊吸附
    for _, case in ipairs({ { { 7 }, nil, "A 列 B" }, { nil, { 3 }, "B 列 A（不必對稱）" } }) do
        local r = route(buildAll(fixture(case[1], case[2], 7, 9), nil, 7), 0, 0, 50, 50)
        assert(r and not passes(r, 50, 0) and r.len > 180 and passes(r, 90, 0),
            "noJunction " .. case[3] .. "：交點不切、繞沒列的 C（len=" .. tostring(r and r.len) .. "）")
    end
    -- 對方沒有相符修正：不生效、計數給 log
    local missing = mod.newBuild(fixture({ 7 }, nil, nil, 9), nil)
    assert(missing.noJunction ~= nil and next(missing.noJunction) == nil and missing.noJunctionMissing == 1,
        "noJunction：對方沒有 repairIndex＝不生效並計數")
    local r1 = route(buildAll(fixture({ 7 }, nil, nil, 9), nil, 7), 0, 0, 50, 50)
    assert(math.abs(r1.len - 100) < 0.01 and passes(r1, 50, 0), "noJunction：對方沒 pin 照舊相通")
    -- 指向自己、別張圖的同序號：不生效
    local selfRef = mod.newBuild(fixture({ 3 }, nil, 7, 9), nil)
    assert(selfRef.noJunctionMissing == 1 and next(selfRef.noJunction) == nil, "noJunction：指向自己不算")
    local other = fixture({ 7 }, nil, 7, 9); other[2].src = "N"
    assert(mod.newBuild(other, nil).noJunctionMissing == 1, "noJunction：只認同圖序號")
    -- 端點吸附也不做：A 列 C → C 南端 (90,6) 不接到 A，A 到 C 中段 (90,30) 只能經 B、D（50+50+41.2+30）
    local rc = route(buildAll(fixture({ 9 }, nil, 7, 9), nil, 7), 0, 0, 90, 30)
    local rcBase = route(buildAll(plain, nil, 7), 0, 0, 90, 30)
    assert(passes(rcBase, 90, 0) and rcBase.len < 125, "noJunction 基準：C 南端 T 字吸附到 A")
    assert(rc and not passes(rc, 90, 0) and passes(rc, 50, 50) and rc.len > 160,
        "noJunction：列了的街端點不吸附（len=" .. tostring(rc and rc.len) .. "）")
end

print("test_nav_route: 全數通過")
