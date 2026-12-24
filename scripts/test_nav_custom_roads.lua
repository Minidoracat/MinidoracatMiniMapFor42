-- 自訂道路併進導航路網的離線回歸（設計稿 plan-minimap-custom-roads-1023 主張 1.2／1.4／5.1）。
-- 甲、抽 _NavRoute.lua 的 navroute-core 區段：吸附與釘住、CUSTOM_SLACK、pn 遮罩、segCustom、
--     零官方街道、加了自訂道路後官方路線逐點不變。
-- 乙、整檔載入（隔離 env，仿 test_nav_kick 11+）：重建生命週期——防抖、換圖後路線快取換新表、
--     重建中又改路、失敗保留舊圖並只告訴玩家一次、換世界丟 pending、nodata／零官方街道。
-- 用法：lua scripts/test_nav_custom_roads.lua [_NavRoute.lua 路徑]
local srcPath = arg[1]
    or "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_NavRoute.lua"

local file = assert(io.open(srcPath, "rb"))
local source = file:read("*a"):gsub("\r\n", "\n")
file:close()

local compile = loadstring or load
local body = assert(source:match("%-%- test:navroute%-core:start\n(.-)\n%-%- test:navroute%-core:end"),
    "找不到 navroute-core 測試區段")
local mod = assert(compile(body .. "\nreturn NavCore\n", "navroute-core"))()

local function road(pts, opts)
    opts = opts or {}
    local sw, ss = {}, {}
    for k = 1, #pts / 2 - 1 do sw[k], ss[k] = opts.width or 4, opts.surface or "dirt" end
    return {
        road = { name = opts.name or "Custom", pts = pts, segWidth = sw, segSurface = ss,
            ends = opts.ends or { "snap", "snap" } },
        usableBy = opts.mask or 1, ownerPn = opts.owner, roadId = opts.id,
    }
end

local function official(pts, width, name)
    return { name = name or "Official", src = "M", width = width or 4, pts = pts }
end

local function build(streetsIn, entries, winnerOf, budget)
    local streets = {}
    for i = 1, #streetsIn do streets[i] = streetsIn[i] end
    if entries then
        local added, skipped = mod.customStreets(entries, streets)
        assert(skipped == 0 and added == #entries, "fixture 的自訂道路都要合法")
    end
    local b = mod.newBuild(streets, winnerOf)
    for _ = 1, 1000000 do
        if mod.step(b, budget or 37) then return b.graph end
    end
    error("build 未完成")
end

local function nodeAt(g, x, y)
    for i = 1, g.nodeCount do
        if math.abs(g.nx[i] - x) < 1e-6 and math.abs(g.ny[i] - y) < 1e-6 then return i end
    end
    return nil
end

local function passes(r, x, y)
    for i = 1, #r.pts, 2 do
        if math.abs(r.pts[i] - x) < 1e-6 and math.abs(r.pts[i + 1] - y) < 1e-6 then return true end
    end
    return false
end

local function find(g, sx, sy, tx, ty, pn)
    return mod.findRoute(g, sx, sy, tx, ty, nil, nil, nil, 12, nil, nil, pn)
end

local function customCount(r)
    local n = 0
    for i = 1, #r.pts / 2 - 1 do
        if r.segCustom[i] then n = n + 1 end
    end
    for k in pairs(r.segCustom) do
        assert(r.segCustom[k] == true and k >= 1 and k <= #r.pts / 2 - 1, "segCustom 只放段號→true")
    end
    return n
end

local CUSTOM_PATH = { 0, 0, 50, 3, 100, 0 }

--------------------------------------------------------------------------------
-- 甲一、中間點不被官方路拉走：(50,3) 離官方路中心 5 格，落在兩路半寬和＋1＝6 內，
-- 沒釘住會 T 字吸到 (50,8)（或被 markKeep 留原點＋短接線，兩路就接上了）
--------------------------------------------------------------------------------
do
    local g = build({ official({ 0, 8, 100, 8 }, 6) }, { road(CUSTOM_PATH) })
    assert(nodeAt(g, 50, 3), "中間點留在原位")
    assert(not nodeAt(g, 50, 8), "官方路不得因自訂道路中間點被切出路口")
    local r = assert(find(g, 0, 0, 100, 0, 0), "沿自訂道路的路線")
    assert(passes(r, 50, 3) and customCount(r) == #r.pts / 2 - 1, "整條走在自訂道路上")
end

-- 甲二、官方端點反向拉：官方死巷端點 (50,2) 的量化 key 比 (50,3) 小，沒釘住時中間點會被拖到
-- (50,2)；釘住後只能官方端點自己接過來
do
    local g = build({ official({ 50, 2, 50, -40 }) }, { road(CUSTOM_PATH) })
    assert(nodeAt(g, 50, 3), "中間點不被官方端點反向拖走")
    assert(not nodeAt(g, 50, 2), "官方死巷端點接到中間點上")
    local r = assert(find(g, 50, -40, 100, 0, 0), "官方死巷接得上自訂道路")
    assert(passes(r, 50, 3), "經過自訂道路原本的中間點")
    assert(not r.segCustom[1] and r.segCustom[#r.pts / 2 - 1], "官方段不標自訂、自訂段標自訂")
end

-- 甲二之一、編輯形狀時排除自己那條路的舊版本：吸到旁邊的官方路；不給 skip 照舊；
-- 別的玩家傳同名 id 不會排除這條；收到的路（沒有 owner）不受影響
do
    local g = build({ official({ 0, 0, 100, 0 }, 4, "Main St") }, {
        road({ 0, 10, 100, 10 }, { mask = 3, owner = 0, id = "r1", name = "Mine" }),
        road({ 0, 30, 100, 30 }, { mask = 1, id = "r1", name = "Received" }),
    })
    local plain = assert(mod.nearestRoad(g, 0, 50, 12, 20))
    assert(plain.custom and plain.name == "Mine" and plain.dist == 2, "不給第 5 參：照舊吸到最近的自訂道路")
    local skip = assert(mod.nearestRoad(g, 0, 50, 12, 20, "r1"), "排除自己那條")
    assert(not skip.custom and skip.name == "Main St" and skip.dist == 12, "排除後吸到旁邊的官方路")
    local other = assert(mod.nearestRoad(g, 1, 50, 12, 20, "r1"))
    assert(other.custom and other.name == "Mine", "pn1 傳同名 id 不排除 pn0 的路")
    local received = assert(mod.nearestRoad(g, 0, 50, 28, 5, "r1"))
    assert(received.name == "Received", "沒有 owner 的路不被排除")
end

-- 甲二之二、自訂道路中間點剛好落在官方死巷端點 (50,5)：那一點照官方規則 T 吸附到 (50,0)，
-- 官方路線和沒有自訂道路時逐點相同（不釘住、也不因自訂段橫拖而保留原端點）
do
    local base = { official({ 0, 0, 100, 0 }), official({ 50, 30, 50, 5 }) }
    local plain = build(base, nil)
    local mixed = build(base, { road({ 20, 40, 50, 5, 80, 40 }) })
    assert(nodeAt(plain, 50, 0) and not nodeAt(plain, 50, 5), "對照：官方死巷端點 T 吸附到 (50,0)")
    assert(nodeAt(mixed, 50, 0), "官方死巷端點照舊 T 吸附")
    for _, q in ipairs({ { 50, 30, 100, 0 }, { 50, 30, 0, 0 }, { 0, 0, 100, 0 }, { 100, 0, 50, 30 } }) do
        local a = assert(find(plain, q[1], q[2], q[3], q[4], 0))
        local r = assert(find(mixed, q[1], q[2], q[3], q[4], 0))
        assert(#a.pts == #r.pts and a.len == r.len and customCount(r) == 0, "官方路線不變")
        for i = 1, #a.pts do assert(a.pts[i] == r.pts[i], "官方路線逐點相同") end
    end
    local via = assert(find(mixed, 20, 40, 100, 0, 0), "自訂道路經同一路口接上官方路")
    assert(passes(via, 50, 0) and via.segCustom[1], "自訂段走到官方路口")
end

-- 甲三、跨 300 格接縫：預切出的 (300,0) 是連續切點；官方端點 (300,-2.5) key 較小也拖不動它
do
    local wof = function(_, _, src) return src end
    local g = build({ official({ 300, -2.5, 300, -40 }) }, { road({ 250, 0, 350, 0 }) }, wof)
    assert(nodeAt(g, 300, 0) and not nodeAt(g, 300, -2.5), "切點留在自訂道路上，官方端點接過來")
    local r = assert(find(g, 250, 0, 350, 0, 0), "跨接縫的自訂道路走得通")
    for i = 2, #r.pts, 2 do assert(r.pts[i] == 0, "跨接縫不折到官方端點") end
    assert(find(g, 300, -40, 350, 0, 0), "官方死巷經接縫切點進自訂道路")
end

-- 甲四、free 端點不接、snap 端點 1 格內接上：官方路 y=0 寬 4、自訂寬 4 → 容差 2＋2＋1＝5
do
    local main = official({ -50, 0, 50, 0 })
    local function joined(endY, ends)
        local g = build({ main }, { road({ 0, 20, 0, endY }, { ends = ends }) })
        return nodeAt(g, 0, 0) ~= nil, g
    end
    assert(joined(4.5, { "free", "snap" }), "對照：snap 端點 4.5 格接上")
    assert(not joined(4.5, { "snap", "free" }), "free 端點不接")
    assert(joined(4.9, { "free", "snap" }), "snap 端點在路緣 1 格內接上")
    assert(not joined(5.5, { "free", "snap" }), "snap 端點超出路緣 1 格不接（ATTACH_SLACK 4.5 會接）")
    local _, g = joined(4.9, { "free", "snap" })
    local r = assert(find(g, 0, 20, 40, 0, 0), "接上後可轉進官方路")
    assert(r.segCustom[1] and not r.segCustom[#r.pts / 2 - 1], "segCustom 只標自訂段")
end

-- 甲五、交叉成路口
do
    local g = build({ official({ -50, 0, 50, 0 }) }, { road({ 0, -30, 0, 30 }, { ends = { "free", "free" } }) })
    local r = assert(find(g, 0, -30, 50, 0, 0), "交叉處可轉彎")
    assert(passes(r, 0, 0) and r.segCustom[1] and not r.segCustom[#r.pts / 2 - 1], "經路口、segCustom 正確")
end

-- 甲六、官方死巷端點貼著自訂道路（路緣 1 格內）才接
do
    local g = build({ official({ 0, 30, 0, 4.8 }), official({ 20, 30, 20, 6 }) }, { road({ -50, 0, 50, 0 }) })
    assert(nodeAt(g, 0, 0), "端點離自訂道路路緣 0.8 格：接上")
    assert(not nodeAt(g, 20, 0), "端點離路緣 2 格：不接（官方之間的 4.5 格間隙不套用）")
end

-- 甲七、pn 遮罩：pn1 的私路 pn0 選不到、也吸附不到
do
    local g = build({ official({ 0, 0, 100, 0 }), official({ 0, 200, 100, 200 }) },
        { road({ 50, 0, 50, 200 }, { mask = 2, name = "Private" }) })
    assert(find(g, 0, 0, 0, 200, 1), "pn1 走得到自己的路")
    assert(find(g, 0, 0, 0, 200, 0) == nil, "pn0 不得借 pn1 的私路")
    assert(find(g, 0, 0, 0, 200, nil) == nil, "沒給 pn 只走官方街道")
    local own = assert(mod.nearestRoad(g, 1, 52, 100, 10), "pn1 吸附到私路")
    assert(own.custom and own.name == "Private" and math.abs(own.dist - 2) < 1e-9, "吸附結果帶道路名與 custom")
    assert(mod.nearestRoad(g, 0, 52, 100, 10) == nil, "pn0 吸附不到 pn1 的私路")
    local other = assert(mod.nearestRoad(g, 0, 52, 100, 500), "pn0 只看得到官方街道")
    assert(not other.custom and other.dist == 100, "最近的是官方街道")
    local start = assert(find(g, 52, 90, 100, 0, 0), "pn0 起點吸附不到私路，改從官方街道起步")
    assert(start.snapDist == 90 and customCount(start) == 0, "起點不在私路上")
end

-- 甲七之一、開車守住車道（issue #2）遇到自訂道路：兩條官方車道只靠 pn1 的私路相通時，pn0 退回原本的走法、不得
-- 變成無路（g.comp 不分玩家）；起點旁有自訂道路時不守
do
    local bridge = road({ 500, 0, 500, 10 }, { mask = 2, name = "Bridge" })
    -- 後一組在 x=100 切成兩條街：不能靠同段直達，退回時要重跑 A*
    for _, streets in ipairs({
        { official({ 0, 0, 500, 0 }), official({ 0, 10, 500, 10 }) },
        { official({ 0, 0, 100, 0 }), official({ 100, 0, 500, 0 }), official({ 0, 10, 100, 10 }), official({ 100, 10, 500, 10 }) },
    }) do
        local g = build(streets, { bridge })
        local mine = assert(find(g, 50, 0, 150, 10, 1), "pn1 走自己的私路過去")
        assert(mine.ey == 10 and math.abs(mine.len - 810) < 1e-6 and customCount(mine) == 1, "pn1 停在對的那一側")
        local r = assert(find(g, 50, 0, 150, 10, 0), "pn0 不得變成無路")
        assert(r.ey == 0 and math.abs(r.len - 100) < 1e-6 and customCount(r) == 0, "pn0 照舊停在自己這一側")
        local off = assert(find(g, 50, -11, 120, 9, 0), "路外起點：pn0 不得變成無路")
        assert(off.sy == 0 and off.ey == 0 and math.abs(off.len - 70) < 1e-6, "路外起點：守住要接 21 格外、身邊的路又過不去時照舊")
        local function open() return mod.routeQuery(g, 50, 0, 150, 10, nil, nil, nil, 12, nil, nil, 0) end
        local q, left = open(), 1000
        while not mod.queryRun(q, 1) do
            left = left - 1
            assert(left > 0, "分幀退回要做得完")
        end
        assert(q.route and #q.route.pts == #r.pts and q.route.len == r.len, "分幀退回等於同步算")
        for k = 1, #r.pts do assert(q.route.pts[k] == r.pts[k], "分幀退回逐點相同") end
        -- 上限剛好等於兩輪合計＝成功，少 1＝在第二輪超量
        local total = q.query.n
        for limit = total - 1, total do
            q = open()
            q.query.limit = limit
            assert(mod.queryRun(q, math.huge) and q.err == nil, "上限：正常收尾")
            if limit == total then
                assert(q.route and not q.exhausted, "上限：夠用就有路")
            else
                assert(q.exhausted and q.route == nil and q.side.wide, "退回時不重設工作量上限")
            end
        end
    end
    -- 起點在同一條路的另一側路肩外：最近的候選正好投影到終點那一點，不得回零長度（自駕開不了）
    local cross = build({ official({ 100, 100, 200, 100 }, 12, "H"), official({ 104.5, 0, 204.5, 200 }, 2, "V") })
    for _, it in ipairs({ { 106.5, 94.5 }, { 94.5, 106.5 } }) do
        local r = assert(find(cross, 150, it[1], 150, it[2], 0))
        assert(math.abs(r.len - 8.3013) < 1e-3, "零長度：改接路外那端的另一條路，實得 " .. r.len)
    end
    -- 背景地標在兩輪之間才掛上：兩條一樣便宜的路，分幀仍要和同步挑同一條
    local tie = build({ official({ -200, 0, 0, 0 }), official({ 0, 0, 0, 100, 200, 100 }), official({ 0, 0, 200, 0, 200, 100 }),
        official({ 200, 100, 300, 100, 300, 200, 200, 200 }), official({ 200, 210, 280, 210 }) },
        { road({ 200, 200, 200, 210 }, { mask = 2 }) })
    local sync = assert(find(tie, -100, 0, 250, 210, 0))
    local job = mod.newAltJob(tie)
    while not mod.stepAlt(job, 1000) do end
    local q = mod.routeQuery(tie, -100, 0, 250, 210, nil, nil, nil, 12, nil, nil, 0)
    assert(not mod.queryRun(q, 1), "還在第一輪")
    tie.altD = job.D
    assert(mod.queryRun(q, math.huge) and #q.route.pts == #sync.pts, "地標中途掛上：做完")
    for k = 1, #sync.pts do assert(q.route.pts[k] == sync.pts[k], "地標中途掛上：逐點相同") end
    local lanes = { official({ 0, 0, 500, 0 }), official({ 0, 10, 500, 10 }), official({ 500, 0, 500, 10 }) }
    local far = assert(find(build(lanes, nil), 50, 0, 150, 10, 0))
    assert(far.ey == 10 and math.abs(far.len - 810) < 1e-6, "沒有自訂道路：守住車道")
    local near = assert(find(build(lanes, { road({ 5, -6, 80, -6 }, { ends = { "free", "free" } }) }), 50, 0, 150, 10, 0))
    assert(near.ey == 0 and math.abs(near.len - 100) < 1e-6, "起點旁有自訂道路：照舊")
end

-- 甲八、segCustom：同段直達、官方＋自訂重疊＝官方、自訂＋自訂＝遮罩聯集
do
    local g = build({ official({ 0, 0, 100, 0 }) }, {
        road({ 0, 0, 100, 0 }, { mask = 1 }),
        road({ 0, 50, 100, 50 }, { mask = 1 }), road({ 0, 50, 100, 50 }, { mask = 3 }),
        road({ 0, 100, 100, 100 }, { mask = 2 }),
    })
    local merged = assert(find(g, 10, 0, 90, 0, 1), "重疊官方段任何人都能走")
    assert(customCount(merged) == 0, "官方＋自訂重疊算官方")
    for _, pn in ipairs({ 0, 1 }) do
        local r = assert(find(g, 10, 50, 90, 50, pn), "自訂＋自訂重疊：兩個遮罩都能走")
        assert(#r.pts == 4 and r.segCustom[1] == true, "同段直達也帶 segCustom")
    end
    assert(find(g, 10, 50, 90, 50, 2) == nil or customCount(find(g, 10, 50, 90, 50, 2)) == 0,
        "聯集不得多出 pn2（1|3 用加法會變 4）")
    local r = assert(find(g, 10, 100, 90, 100, 1))
    assert(#r.pts == 4 and r.segCustom[1], "自訂道路同段直達")
end

-- 甲九、零官方街道：只有自訂道路也能建圖選路
do
    local g = build({}, { road({ 0, 0, 100, 0, 100, 100 }), road({ 50, -50, 50, 50 }, { ends = { "free", "free" } }) })
    local r = assert(find(g, 0, 0, 100, 100, 0), "只有自訂道路也能選路")
    assert(customCount(r) == #r.pts / 2 - 1, "整條都是自訂段")
    assert(find(g, 50, -50, 100, 100, 0), "自訂道路之間的交叉成路口")
end

-- 甲九之一、超大世界座標（Real USA 出生區 y 到 7.7 萬）：舊上限 ±32,767 會把自訂道路整條略過、畫面沒提示
-- （林落回報）。官方路與自訂道路都在 (100000, 77000) 一帶照常建圖選路，節點不撞 key
do
    local g = build({ official({ 100000, 77000, 100400, 77000 }), official({ 100000, 77100, 100400, 77100 }) },
        { road({ 100200, 77000, 100200, 77100 }, { ends = { "snap", "snap" } }) })
    local r = assert(find(g, 100010, 77000, 100390, 77100, 0), "Real USA 座標的自訂道路可選路")
    assert(customCount(r) >= 1, "路線經過自訂道路（兩條官方路只靠它相通）")
    assert(nodeAt(g, 100200, 77000) and nodeAt(g, 100200, 77100), "接點成路口")
end

-- 甲十、壞資料整條略過，好的照收
do
    local out = {}
    local bad = road({ 0, 0, 10, 0 })
    bad.road.segWidth[1] = 0
    local added, skipped = mod.customStreets({
        road({ 0, 0, 10, 0 }, { mask = 0 }), road({ 0, 0, 10, 0 }, { mask = 16 }), bad,
        road({ 0, 0, 10, 0 }, { mask = 1.5 }), { road = { pts = { 1, 1 } }, usableBy = 1 },
        road({ 0, 0, 10, 0, 20, 0 }, { mask = 15 }),
    }, out)
    assert(added == 1 and skipped == 5 and #out == 1, "只收合法的那一條")
    assert(out[1].custom and out[1].searchable == false and out[1].width == 4 and out[1].src == nil,
        "形狀同 RoadPatch add、不參與搜尋、沒有來源目錄")
end

-- 正式路網（RoadPatches 的官方幾何＋修正），甲十一與甲十三共用
dofile("MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/shared/MinidoracatMiniMapRoadPatches.lua")
local officialMembers = {}
for m in pairs(MinidoracatMiniMapRoadPatches.geometrySet) do officialMembers[#officialMembers + 1] = m end
table.sort(officialMembers)
local function officialStreets()
    local patch = MinidoracatMiniMapRoadPatches
    local out = {}
    for _, member in ipairs(officialMembers) do
        local geometry, widthQ = member:match("^(.-)|w:(%-?%d+)$")
        local pts, field = {}, 0
        for token in geometry:gmatch("[^:]+") do
            field = field + 1
            if field > 1 then pts[#pts + 1] = tonumber(token) / 2 end
        end
        out[#out + 1] = { name = "s" .. #out, src = patch.targetSrc, width = tonumber(widthQ) / 2, pts = pts }
    end
    assert(mod.applyRoadPatches(out, patch))
    return out
end

-- 甲十一、官方圖加了不相干的自訂道路：官方路線逐點不變（含分批建圖）
do
    local streets = officialStreets
    local wof = function(_, _, src) return src end
    local plain = build(streets(), nil, wof, 5000)
    local far = road({ 1000, 1000, 1000, 1300, 1300, 1300 }, { width = 16 })
    local mixed = build(streets(), { far }, wof, 211)
    math.randomseed(7)
    for _ = 1, 120 do
        local sx, sy = math.random(3000, 15000), math.random(3000, 15000)
        local tx, ty = math.random(3000, 15000), math.random(3000, 15000)
        local a, b = find(plain, sx, sy, tx, ty, 0), find(mixed, sx, sy, tx, ty, 0)
        assert((a == nil) == (b == nil), "官方路線有無一致")
        if a then
            assert(#a.pts == #b.pts and a.len == b.len and a.cost == b.cost, "官方路線長度一致")
            for i = 1, #a.pts do assert(a.pts[i] == b.pts[i], "官方路線逐點一致") end
            assert(customCount(b) == 0, "官方路線不標自訂")
        end
    end
end

-- 甲十二、目標旁的自訂死路不得擠掉官方終點候選（2026-10-23 E2E：徒步離目標 95 m 卻被迫繞 506 格）。
-- 目標 (150,63) 離 QR 52.5 格（要從 L1、L2 繞過去）、離 M1 63 格；自訂道路從 QR 接到目標。
-- 徒步（×3）照存路前停在 M1 越野接近（344 < 沿自訂道路 595）；車上（×12）走自訂道路到目標（595 < 911）
do
    local streetsIn = {
        official({ 0, 0, 200, 0 }, 4, "M1"), official({ 0, 0, 0, 200 }, 4, "L1"),
        official({ 0, 200, 202.5, 200 }, 4, "L2"), official({ 202.5, 200, 202.5, 40 }, 4, "QR"),
    }
    local plain = build(streetsIn)
    local g = build(streetsIn, { road({ 202.5, 63, 176, 55, 150, 63 }, { ends = { "snap", "free" } }) })
    local function walk(gr) return mod.findRoute(gr, 0, 5, 150, 63, nil, nil, nil, 3, nil, nil, 0) end
    local base, r = assert(walk(plain), "存路前徒步有路"), assert(walk(g), "存路後徒步有路")
    assert(math.abs(base.ex - 150) < 1e-6 and math.abs(base.ey) < 1e-6, "存路前停在 M1 上離目標最近處")
    assert(customCount(r) == 0 and r.ex == base.ex and r.ey == base.ey and r.len == base.len,
        "徒步：自訂死路不擠掉官方候選，照存路前走 M1、越野接近")
    local car = assert(find(g, 0, 5, 150, 63, 0), "車上有路")
    assert(customCount(car) > 0 and math.abs(car.ex - 150) < 1e-6 and math.abs(car.ey - 63) < 1e-6,
        "車上：沿自訂道路開到目標")
end

-- Riverside：東口連通，西口 free。不能從西邊跳上車道，也不能只圖近停在主路。
do
    local x = 6220.5
    local streets = { official({ 6000, 5283, 6315, 5283 }, 10), official({ 6243, 5288, 6243, 5396 }, 8) }
    local function graph(pts, ends, mask)
        return build(streets, { road(pts, { ends = ends, mask = mask }) }, function(_, _, src) return src end)
    end
    local function east(y)
        return graph({ 6278.5, 5283, 6278.5, y, x, y, x, 5275 }, { "snap", "free" })
    end
    local g = east(5246)
    local function viaEast(r)
        assert(r.snapDist == 0 and passes(r, 6278.5, 5283) and r.ey == 5275 and customCount(r) > 0,
            "車從東口進，停在距站點一格的西端")
    end
    viaEast(assert(find(g, 6243, 5380, x, 5276, 0)))
    viaEast(assert(find(g, x, 5283, x, 5276, 0))) -- 同段直達也是候選
    local q = mod.routeQuery(g, 6243, 5380, x, 5276, nil, nil, nil, 12, nil, 2, 0)
    while not mod.queryRun(q, 1) do end
    viaEast(assert(q.route))
    local function onMain(r)
        assert(r.ey == 5283 and customCount(r) == 0, "保留主路而非硬鎖自訂路")
    end
    onMain(assert(mod.findRoute(g, 6243, 5380, x, 5276, nil, nil, nil, 3, nil, nil, 0)))
    onMain(assert(mod.findRoute(g, 6243, 5380, x, 5276, 6278.5, 5260, 6, 12, nil, nil, 0)))
    onMain(assert(find(east(4900), 6243, 5380, x, 5276, 0)))
    onMain(assert(find(g, 6243, 5380, x, 5276.5, 0)))
    onMain(assert(find(g, 6243, 5380, x, 5276, 1)))
    local r = assert(find(g, x, 5283, x, 5245, 0))
    assert(r.snapDist == 0 and passes(r, 6278.5, 5283), "不能從西端起步抄近路")
    for _, y in ipairs({ 5283, 5275.5, 5275 }) do
        local joined = graph({ x, y, x, 5240 })
        assert(find(joined, 6243, 5380, x, 5245, 0).ey == 5245, "中線、7.5、8 格合法入口")
    end
    local short = graph({ x, 5283, x, 5260 })
    assert(find(short, 6243, 5380, x, 5245, 0).ey == 5260, "只畫到半途不自動延伸")
    for _, island in ipairs({
        graph({ x, 5273.5, x, 5240 }), graph({ x, 5278, x, 5240 }, { "free", "snap" }),
        graph({ x, 5283, x, 5240 }, nil, 2),
        graph({ x - 50, 5273.5, x + 50, 5273.5 }, { "free", "free" }),
    }) do
        onMain(assert(find(island, x, 5283, x, 5245, 0)))
        onMain(assert(find(island, 6243, 5380, x, 5245, 0)))
    end
    assert(mod.nearestRoad(g, 0, 6100, 5278, 30).onRoad, "寬路路緣仍在路面")
    assert(not mod.nearestRoad(g, 0, 6100, 5273.5, 30).onRoad, "不能自動跨過路緣外的缺口")
    assert(not mod.nearestRoad(g, 0, 5997, 5283, 30).onRoad, "不延長官方死巷")
    local deadEnd = build({ official({ 10950, 9744, 11002, 9744 }) })
    local len = math.sqrt(76^2 + 28^2)
    local function diagonal(d)
        return mod.nearestRoad(deadEnd, 0, 11002 + d * 76 / len, 9744 + d * 28 / len, 30).onRoad
    end
    assert(diagonal(1) and not diagonal(1.000001), "斜向點在端點外正好一格才吸附")
end

-- 甲十三、6000 段自訂道路擠在鎮上也建得出圖（2026-10-23 RoadsPerfE2E：實機建圖一律
-- pair scan work limit exceeded）。外框預篩只處理真的靠近的段對；每 tick 預算 900 下，
-- 建圖 tick 數要和官方路網同一量級（沒預篩要 2593 tick≈60fps 43 秒，預篩後 430）。
do
    local list = {}
    for r = 1, 20 do
        local pts = {}
        for k = 0, 299 do
            pts[#pts + 1] = 10500 + 2 * k
            pts[#pts + 1] = 9400 + 20 * r + 6 * math.sin(k / 8)
        end
        list[r] = road(pts, { id = "dense" .. r, name = "Dense" .. r })
    end
    local streets = officialStreets()
    assert(mod.customStreets(list, streets) == 20, "20 條密集自訂道路都要收")
    local b = mod.newBuild(streets, function(_, _, src) return src end)
    local ticks = 0
    repeat ticks = ticks + 1 until mod.step(b, 900)
    assert(ticks < 1000, "6000 段密集自訂道路要在 1000 tick 內建完：" .. ticks)
    local sx, sy = 10520, 9600 + 6 * math.sin(10 / 8)
    local tx, ty = 11080, 9600 + 6 * math.sin(290 / 8)
    local r = assert(find(b.graph, sx, sy, tx, ty, 0), "沿密集區中間那條自訂道路走得通")
    assert(customCount(r) > 0, "路線走在自訂道路上")
end

-- 甲十四、自訂道路鏈（stepChains）：A* 從路口沿鏈直接到下一個路口，路線重建再補回中間點。同一張圖拿掉
-- skipTo／chainOf 就是逐點展開，兩邊要給同一條路線：經過整條跳過的鏈（逐段路面、路寬、自訂標記都補回）、
-- 起訖在鏈中間、起訖在同一條鏈、避讓圈壓在跳過的鏈上（懲罰不能漏算）、遮罩不含這位玩家、環狀鏈、死路支線。
-- 正方形官方路（400×300）；A＝y150 橫越的鋸齒路（pn0，路面路寬逐段換），B＝x200 縱越（只給 pn1），兩條在中心交叉；
-- C＝頂邊 (100,300) 出去再回到同一點的環；D＝底邊 (300,0) 往下的死路。起訖刻意不對稱，避免兩條路線同成本。
do
    local function zigzag(x1, y1, x2, y2, n)
        local dx, dy = (x2 - x1) / n, (y2 - y1) / n
        local len = math.sqrt(dx * dx + dy * dy)
        local pts = {}
        for k = 0, n do
            local off = (k == 0 or k == n) and 0 or (k % 2 == 0 and 1 or -1)
            pts[#pts + 1] = x1 + dx * k - dy / len * off
            pts[#pts + 1] = y1 + dy * k + dx / len * off
        end
        return pts
    end
    local SURF = { "paved", "gravel", "dirt" }
    local A = road(zigzag(0, 150, 400, 150, 100), { name = "A" })
    for k = 1, 100 do A.road.segSurface[k], A.road.segWidth[k] = SURF[1 + math.floor(k / 9) % 3], 3 + k % 4 end
    local streetsIn = {
        official({ 0, 0, 400, 0 }), official({ 400, 0, 400, 300 }),
        official({ 400, 300, 0, 300 }), official({ 0, 300, 0, 0 }),
    }
    local entries = {
        A,
        road(zigzag(200, 0, 200, 300, 75), { name = "B", mask = 2 }),
        road({ 100, 300, 100, 340, 140, 340, 140, 320, 100, 300 }, { name = "C" }),
        road(zigzag(300, 0, 300, -80, 20), { name = "D", ends = { "snap", "free" } }),
    }
    local g, ref = build(streetsIn, entries), build(streetsIn, entries)
    ref.skipTo, ref.chainOf = nil, nil
    assert(g.chainCount and g.chainCount >= 4, "自訂道路建成鏈（否則以下比對沒有意義）")
    local function both(sx, sy, tx, ty, pn, w, ax, ay, ar)
        return mod.findRoute(g, sx, sy, tx, ty, ax, ay, ar, w, nil, nil, pn),
            mod.findRoute(ref, sx, sy, tx, ty, ax, ay, ar, w, nil, nil, pn)
    end
    local function same(label, sx, sy, tx, ty, pn, ax, ay, ar)
        local a, b = both(sx, sy, tx, ty, pn, 12, ax, ay, ar)
        assert(a and b, label .. "：兩邊都有路")
        assert(#a.pts == #b.pts, label .. "：點數相同")
        for i = 1, #a.pts do assert(a.pts[i] == b.pts[i], label .. "：逐點相同") end
        for i = 1, #a.pts / 2 - 1 do
            assert(a.segSurface[i] == b.segSurface[i] and a.segWidth[i] == b.segWidth[i]
                and a.segCustom[i] == b.segCustom[i], label .. "：逐段路面、路寬、自訂標記相同")
        end
        assert(a.len == b.len and a.cost == b.cost and a.avoidPenalty == b.avoidPenalty, label .. "：長度與成本相同")
        return a
    end
    local across = same("起訖在官方路、中間整條跳過 A 的兩段", -5, 100, 405, 200, 0)
    assert(customCount(across) > 90 and passes(across, 0, 150) and passes(across, 400, 150), "走 A 橫越")
    same("起訖在 A 的兩條鏈中間", 50, 153, 330, 147, 0)
    same("起訖在 A 的同一條鏈", 50, 153, 150, 147, 0)
    local detour = same("避讓圈壓在 A 右半", -5, 100, 405, 230, 0, 300, 150, 10)
    assert(customCount(detour) == 0 and detour.avoidPenalty == 0, "繞官方路避開")
    assert(customCount(same("pn1 沿 B 縱越", 180, -5, 205, 305, 1)) > 60, "pn1 走 B")
    assert(customCount(same("pn0 不能走 B", 180, -5, 205, 305, 0)) == 0, "pn0 繞官方路")
    same("起點在環上", 120, 343, 405, 250, 0)
    same("起點在死路支線中間", 303, -60, -5, 280, 0)
    -- 隨機起訖：同成本的路線可能不同，只比總成本（route 成本＋懲罰＋兩端接近距離×權重）
    local function objective(r, sx, sy, tx, ty, w)
        return r.cost + r.avoidPenalty + w * (math.sqrt((sx - r.sx) ^ 2 + (sy - r.sy) ^ 2)
            + math.sqrt((tx - r.ex) ^ 2 + (ty - r.ey) ^ 2))
    end
    math.randomseed(14)
    for q = 1, 300 do
        local sx, sy, tx, ty = math.random(-20, 420), math.random(-100, 360), math.random(-20, 420), math.random(-100, 360)
        local pn, w = q % 2, q % 3 == 0 and 3 or 12
        local ax, ay, ar
        if q % 4 == 0 then ax, ay, ar = math.random(0, 400), math.random(-80, 340), math.random(3, 30) end
        local a, b = both(sx, sy, tx, ty, pn, w, ax, ay, ar)
        assert((a == nil) == (b == nil), "隨機 #" .. q .. "：有無路線一致")
        if a then
            assert(math.abs(objective(a, sx, sy, tx, ty, w) - objective(b, sx, sy, tx, ty, w)) < 1e-6,
                "隨機 #" .. q .. "：總成本相同")
        end
    end
end

-- 甲十四之一、兩條遮罩不同的自訂道路首尾相接：接點只有兩條邊也是路口，不能併成一條鏈（否則 pn0 會被放進
-- 只給 pn1 的那一半）。O1、O2 兩條官方路只靠東邊 360 格的繞路相通；E（pn0）從 O1 到 (50,30)、F（只給 pn1）接到 O2。
do
    local streetsIn = {
        official({ 0, 0, 100, 0 }), official({ 0, 60, 100, 60 }),
        official({ 100, 0, 400, 0, 400, 60, 100, 60 }),
    }
    local entries = {
        road({ 50, 0, 52, 10, 48, 20, 50, 30 }, { name = "E" }),
        road({ 50, 30, 52, 40, 48, 50, 50, 60 }, { name = "F", mask = 2 }),
    }
    local g, ref = build(streetsIn, entries), build(streetsIn, entries)
    ref.skipTo, ref.chainOf = nil, nil
    local a = assert(find(g, 40, -5, 40, 65, 0), "pn0 有路")
    local b = assert(find(ref, 40, -5, 40, 65, 0), "逐點展開也有路")
    assert(customCount(a) == 0 and a.len == b.len and a.cost == b.cost, "pn0 不走 F，繞東邊官方路")
    assert(customCount(assert(find(g, 40, -5, 40, 65, 1))) == 0, "pn1 不能走 E，同樣繞路")
    local fromE = assert(find(g, 52, 25, 40, 65, 0), "pn0 從 E 中間出發有路")
    assert(not passes(fromE, 52, 40) and not passes(fromE, 48, 50) and fromE.len > 300, "pn0 從 E 中間出發也不能接 F")
end

--------------------------------------------------------------------------------
-- 乙、整檔載入：重建生命週期
--------------------------------------------------------------------------------
local LOT_DIR = "Muldraugh, KY"
local function javaList(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end
local function event()
    local handlers = {}
    return {
        Add = function(fn) handlers[#handlers + 1] = fn end,
        fire = function() for i = 1, #handlers do handlers[i]() end end,
    }
end
local function record(pts, name)
    return {
        getNumPoints = function() return #pts / 2 end,
        getUntranslatedText = function() return name end,
        getTranslatedText = function() return name end,
        getWidth = function() return 5 end,
        getPointX = function(_, i) return pts[i * 2 + 1] end,
        getPointY = function(_, i) return pts[i * 2 + 2] end,
    }
end
-- 兩條不相連的官方街；玩家在 R1 西端，目標 R2 西端，只能經自訂道路
local function baseRecords()
    return { record({ 3100, 3100, 3400, 3100 }, "R1"), record({ 3100, 3300, 3400, 3300 }, "R2") }
end
local V1 = road({ 3200, 3100, 3200, 3300 }, { name = "Farm Track", owner = 0, id = "r1" })
local V2 = road({ 3200, 3100, 3250, 3200, 3200, 3300 }, { name = "Farm Track" })
local V3 = road({ 3200, 3100, 3150, 3200, 3200, 3300 }, { name = "Farm Track" })
local V4 = road({ 3200, 3100, 3260, 3200, 3200, 3300 }, { name = "Farm Track" })
local function fillers(list)
    for f = 1, 6 do
        local pts = {}
        for k = 0, 299 do pts[k * 2 + 1], pts[k * 2 + 2] = 5000 + k * 2, 5000 + f * 50 + (k % 2) end
        list[#list + 1] = road(pts, { name = "Filler" })
    end
    return list
end
-- 自訂道路段數超過建圖硬上限（MAX_RAW_SEGMENTS 131072）：33 條 × 4095 段
local function overflow()
    local list = {}
    for f = 1, 33 do
        local pts = {}
        for k = 0, 4095 do pts[k * 2 + 1], pts[k * 2 + 2] = 8000 + k * 2, 8000 + f * 20 end
        list[#list + 1] = road(pts, { name = "Too many" })
    end
    return list
end

local function world(records, list, src)
    local W = { clock = 1000, prints = {}, msgs = {}, list = list, records = records }
    local container = { streets = javaList(records) }
    W.count = #records > 0 and 1 or 0
    local streetsAPI = {
        getStreetDataCount = function() return W.count end,
        getStreetDataByRelativeFileName = function(_, rel)
            return W.count > 0 and rel == "media/maps/" .. LOT_DIR .. "/streets.xml" and container or nil
        end,
        getStreetDataByIndex = function(_, i) return W.count > 0 and i == 0 and container or nil end,
    }
    W.surface = { mapAPI = { getStreetsAPI = function() return streetsAPI end } }
    local player = {
        getX = function() return 3100 end, getY = function() return 3100 end,
        getVehicle = function() return nil end,
    }
    local tick, gameStart = event(), event()
    local env = {
        math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
        type = type, tostring = tostring, tonumber = tonumber,
        error = error, pcall = pcall, select = select,
        print = function(line) W.prints[#W.prints + 1] = tostring(line) end,
        Events = { OnTick = event(), OnTickEvenPaused = tick, OnGameStart = gameStart },
        MinidoracatMiniMapAPI = {},
        MinidoracatMiniMapCore = {
            ready = true,
            getBoolOption = function(_, default) return default end,
            getLoadedMapDirs = function() return { [LOT_DIR] = 1 } end,
            roadsActive = function(max)
                W.lastMax = max
                return W.list
            end,
            navMessage = function(pn, text, good) W.msgs[#W.msgs + 1] = { pn = pn, text = text, good = good } end,
        },
        getText = function(key) return key end,
        fileExists = function() return true end,
        getLotDirectories = function() return javaList({ LOT_DIR }) end,
        getStreets = function(data) return data.streets end,
        getSpecificPlayer = function(pn) return pn == 0 and player or nil end,
        getTimestampMs = function() return W.clock end,
        ISWorldMap_instance = W.surface,
    }
    if setfenv then
        local chunk = assert(compile(src or source, "navroute-full"))
        setfenv(chunk, env)
        chunk()
    else
        assert(load(src or source, "navroute-full", "t", env))()
    end
    W.core, W.api, W.gameStart = env.MinidoracatMiniMapCore, env.MinidoracatMiniMapAPI, gameStart
    W.env = env
    function W.run(n) for _ = 1, n or 1 do tick.fire() end end
    function W.wait(pred)
        for _ = 1, 600 do
            if pred() then return true end
            tick.fire()
        end
        return pred()
    end
    function W.state() return select(2, W.api.getNavGraph()) end
    function W.graph() return (W.api.getNavGraph()) end
    function W.change(newList)
        W.list = newList
        W.core.navCustomRoadsChanged()
    end
    function W.rebuilt()
        local n = 0
        for _, line in ipairs(W.prints) do
            if line:find("graph rebuilt", 1, true) then n = n + 1 end
        end
        return n
    end
    return W
end

local function routeTo(W) return W.api.requestRoute(0, 3100, 3300) end

-- 乙一：第一次建圖就帶自訂道路；吸附照 pn 遮罩
local W = world(baseRecords(), { V1 })
W.core.navKickEngine(W.surface)
assert(W.wait(function() return W.state() == "ready" end), "首次建圖 ready")
assert(W.lastMax == 131072 - 2, "roadsActive 的段數上限扣掉官方段數")
local r1 = assert(routeTo(W), "經自訂道路接兩條官方街")
assert(customCount(r1) > 0 and passes(r1, 3200, 3200) == false and W.core.navGraphState() == "ready")
local hit = assert(W.core.navNearestRoad(0, 3205, 3200, 20), "畫線吸附到自訂道路")
assert(hit.custom and hit.name == "Farm Track" and hit.dist == 5 and hit.x == 3200 and hit.y == 3200)
assert(W.core.navNearestRoad(1, 3205, 3200, 20) == nil, "pn1 看不到 pn0 的路")
local skipped = assert(W.core.navNearestRoad(0, 3205, 3200, 200, "r1"), "第 5 參轉給核心")
assert(not skipped.custom and skipped.dist == 100, "編輯中的路不吸回自己的舊版本")
assert(W.core.navNearestRoad(0, 3205, 3200, 0 / 0) == nil and W.core.navNearestRoad(4, 3205, 3200, 20) == nil,
    "壞參數回 nil")

-- 乙二：改形狀 → 防抖期間照舊服務 → 換圖後同目標拿到新表、新形狀
local g1 = W.graph()
W.change({ V2 })
assert(W.core.navGraphState() == "building", "剛改的路還沒併進路網")
W.run(5)
assert(W.graph() == g1 and W.state() == "ready", "防抖期間不重建、舊圖照常 ready")
assert(routeTo(W) == r1, "換圖前同目標沿用同一顆快取")
W.clock = W.clock + 1000
assert(W.wait(function() return W.graph() ~= g1 end), "防抖到期後換圖")
assert(W.state() == "ready" and W.core.navGraphState() == "ready")
local r2 = assert(routeTo(W))
assert(r2 ~= r1, "換圖後同目標回新的 route 表（偏航 12 格內也不沿用舊快取）")
assert(passes(r2, 3250, 3200) and not passes(r1, 3250, 3200), "新路線照新形狀")

-- 乙三：重建中又改路 → 舊結果丟掉，只換最後一版
local g2, rebuiltBefore = W.graph(), W.rebuilt()
W.change(fillers({ V3 }))
W.clock = W.clock + 1000
W.run(3)
assert(W.graph() == g2 and W.core.navGraphState() == "building", "fixture 要讓重建跨多個 tick")
W.change(fillers({ V4 }))
W.run(10)
assert(W.graph() == g2, "過期的 pending 不得換上去")
W.clock = W.clock + 1000
assert(W.wait(function() return W.graph() ~= g2 end))
local r4 = assert(routeTo(W))
assert(passes(r4, 3260, 3200) and not passes(r4, 3150, 3200), "換上的是最後一版")
assert(W.rebuilt() == rebuiltBefore + 1, "中間那版沒有換上")

-- 乙四：建圖失敗保留舊圖、告訴玩家一次、同一版不再重試；改回合法的路就恢復
local g4 = W.graph()
W.change(overflow())
W.clock = W.clock + 1000
W.run(20)
assert(W.graph() == g4 and W.state() == "ready", "失敗保留舊圖")
assert(#W.msgs == 1 and W.msgs[1].pn == 0 and W.msgs[1].good == false
    and W.msgs[1].text == "UI_MinidoracatMiniMap_RoadNavBuildFailed", "告訴玩家一次")
W.run(50)
assert(#W.msgs == 1 and W.core.navGraphState() == "ready", "同一版不重試、不重複通知")
assert(routeTo(W) and passes(routeTo(W), 3260, 3200), "舊圖照常選路")
W.change({ V1 })
W.clock = W.clock + 1000
assert(W.wait(function() return W.graph() ~= g4 end) and not passes(routeTo(W), 3260, 3200), "改路後恢復")

-- 乙五：換世界丟掉 pending（新世界的道路不同；舊世界那版不得在新世界換上）
W.change(fillers({ V2 }))
W.clock = W.clock + 1000
W.run(3)
assert(W.core.navGraphState() == "building")
W.gameStart.fire()
W.run(30)
assert(W.graph() == nil and W.state() == "idle", "換世界後 pending 不得換上")
W.list = { V1 }
W.core.navKickEngine(W.surface)
assert(W.wait(function() return W.state() == "ready" end), "新世界建圖")
W.run(300) -- 上一世界那版若沒丟掉，這段時間足夠它建完換上
assert(not passes(routeTo(W), 3250, 3200), "新世界只用新世界的道路")

-- 乙六：讀不到官方街道（nodata）：沒有自訂道路維持 idle；有就只用自訂道路建圖
local empty = world({}, {})
empty.core.navKickEngine(empty.surface)
empty.run(10)
assert(empty.state() == "idle" and empty.graph() == nil, "沒自訂道路：照舊 nodata idle")
empty.change({ V1 })
assert(empty.wait(function() return empty.state() == "ready" end), "畫了路就建圖")
local onlyCustom = assert(empty.api.requestRoute(0, 3200, 3300), "只有自訂道路也能選路")
assert(customCount(onlyCustom) == #onlyCustom.pts / 2 - 1)
-- 冷啟動先探到空的那一側：官方街道其實讀得到 → 改抽官方街道、併進自訂道路
for _, rec in ipairs(baseRecords()) do empty.records[#empty.records + 1] = rec end
empty.count = 1
assert(empty.wait(function() return empty.state() == "extracting" end), "探到官方街道就重抽")
assert(empty.wait(function() return empty.state() == "ready" end))
local both = assert(empty.api.requestRoute(0, 3100, 3300), "官方街道＋自訂道路")
assert(customCount(both) > 0 and customCount(both) < #both.pts / 2 - 1)
-- 沒有官方街道的地圖刪光自訂道路：回 nodata
local again = world({}, { V1 })
again.core.navKickEngine(again.surface)
assert(again.wait(function() return again.state() == "ready" end))
again.change({})
again.clock = again.clock + 1000
assert(again.wait(function() return again.state() == "idle" end) and again.graph() == nil, "刪光回 idle")

-- 乙七：抽到的全是鐵路（零官方街道、outN==0）→ failed；畫了路就從 failed 建起來
local rails = world({ record({ 3100, 3100, 3400, 3100 }, "Some Railroad") }, {})
rails.core.navKickEngine(rails.surface)
assert(rails.wait(function() return rails.state() == "failed" end), "沒有路：failed")
rails.change({ V1 })
rails.clock = rails.clock + 1000
assert(rails.wait(function() return rails.state() == "ready" end), "畫了路就建圖")
assert(rails.api.requestRoute(0, 3200, 3300), "只有自訂道路也能選路")

-- 乙八：第一次建圖就因自訂道路失敗 → 退回只有官方街道，告訴玩家一次
local fallback = world(baseRecords(), overflow())
fallback.core.navKickEngine(fallback.surface)
assert(fallback.wait(function() return fallback.state() == "ready" end), "退回官方街道")
assert(#fallback.msgs == 1, "告訴玩家一次")
assert(fallback.api.requestRoute(0, 3400, 3100), "官方街道照常選路")
assert(fallback.core.navGraphState() == "ready")

-- 乙九：第一次建圖跑到一半才因自訂道路失敗（一條路來回穿過 R1 同一段 299 次，超過單段切點上限）
-- → 同樣退回官方街道
local zig = {}
for k = 0, 299 do zig[k * 2 + 1], zig[k * 2 + 2] = 3101 + k, 3100 + (k % 2 == 0 and -5 or 5) end
local midway = world(baseRecords(), { road(zig, { name = "Zigzag" }) })
midway.core.navKickEngine(midway.surface)
assert(midway.wait(function() return midway.state() ~= "extracting" and midway.state() ~= "idle" end))
assert(midway.wait(function() return midway.state() == "ready" end), "建圖中途失敗也退回官方街道")
assert(#midway.msgs == 1 and midway.api.requestRoute(0, 3400, 3100), "告訴玩家一次、官方街道照常")

-- 乙十：大路網（把 LARGE_GRAPH_NODES 壓到 1、查詢一定分幀）換上新圖時，行駛中的路線不能斷：換圖之後的
-- requestRoute 先照回舊表、state 照常 ok（AutoDrive 拿到 building 會立刻交還控制），背景照新圖算完才換新表。
-- 小路網照舊清快取、同步重算（乙二）
local largeSrc = source:gsub("\nlocal LARGE_GRAPH_NODES = %d+", "\nlocal LARGE_GRAPH_NODES = 1")
    :gsub("\nlocal QUERY_SYNC_WORK = %d+", "\nlocal QUERY_SYNC_WORK = 1")
    :gsub("\nlocal QUERY_TICK_WORK = %d+", "\nlocal QUERY_TICK_WORK = 2")
assert(largeSrc ~= source, "fixture：常數要改得到")
local L = world(baseRecords(), { V1 }, largeSrc)
L.core.navKickEngine(L.surface)
assert(L.wait(function() return L.state() == "ready" end), "大路網版首次建圖 ready")
local lr, lstate = routeTo(L)
assert(lr == nil and lstate == "building", "大路網第一次算路回 building")
assert(L.wait(function() return (routeTo(L)) ~= nil end), "背景算完")
local l1 = routeTo(L)
local lg = L.graph()
L.change({ V2 })
L.clock = L.clock + 1000
assert(L.wait(function() return L.graph() ~= lg end), "換上新圖")
local kept, keptState = routeTo(L)
assert(kept == l1 and keptState == "ok", "換圖後先照回舊表、state ok，實得 " .. tostring(keptState))
assert(L.wait(function() return routeTo(L) ~= l1 end), "背景照新圖算完換新表")
local l2 = routeTo(L)
assert(passes(l2, 3250, 3200) and not passes(l1, 3250, 3200), "新表照新形狀")

-- v15：真行程、真路網與快取。站點在路外時，只有從原終錨出發、不碰其他道路才可交給自駕驗鋪面。
do
    local f = assert(io.open((srcPath:gsub("_NavRoute.lua$", "_Itinerary.lua")), "rb"))
    local itinerary = f:read("*a")
    f:close()
    local function approach(active, visible, extra, main, startY)
        local records = { record(main or { 3100, 3100, 3400, 3100 }, "Main"), extra }
        local w = world(records, active)
        local env, core, api = w.env, w.core, w.api
        local player, md = env.getSpecificPlayer(0), {}
        if startY then player.getX, player.getY = function() return 3200 end, function() return startY end end
        player.getModData, player.isDead = function() return md end, function() return false end
        player.getVehicle = function() return { isStopped = function() return true end } end
        env.rawget, env.isClient, env.Events.OnCreatePlayer = rawget, function() return false end, event()
        core.navGateAllows = function() return true end
        core.roadsReady = function() return true end
        core.roadsVisible = function() return visible end
        local chunk
        if setfenv then chunk = assert(compile(itinerary)); setfenv(chunk, env)
        else chunk = assert(load(itinerary, "itinerary", "t", env)) end
        chunk()
        assert(api.navApiVersion >= 15 and core.navLoadItinerary(0))
        assert(core.navSetTarget(0, 3200, 3140))
        core.navKickEngine(w.surface)
        assert(w.wait(function() return w.state() == "ready" end))
        local r = assert(api.requestRoute(0, 3200, 3140))
        return w, r, api.canApproachNavLeg
    end
    local _, _, straight = approach({}, {}, nil, { 3100, 3100, 3200, 3100, 3300, 3100, 3400, 3100 })
    assert(straight(0, 3200, 3100, 3200, 3140, 3), "同一直路的形狀點不是路口")
    local _, _, gap = approach({}, {}, record({ 3210, 3100, 3400, 3100 }, "Main"), { 3100, 3100, 3200, 3100 })
    assert(gap(0, 3200, 3100, 3200, 3140, 7) and not gap(0, 3200, 3100, 3200, 3140, 8),
        "同名同寬直路斷開 10 格：掃到對面路段就不能當作相鄰切點")
    for _, points in ipairs({
        { 3100, 3100, 3198, 3100, 3400, 3100 },
        { 3100, 3100, 3202, 3100, 3400, 3100 },
        { 3100, 3100, 3195, 3100, 3198, 3100, 3202, 3100, 3400, 3100 },
    }) do
        local shape, at, near = approach({}, {}, nil, points)
        if at.ex ~= 3200 then
            assert(not near(0, at.ex, at.ey, 3200, 3140, 8), "錯開垂足後斜距超過 40 格仍要拒絕")
        end
        assert(shape.core.navSetTarget(0, 3200, 3138))
        local anchor = assert(shape.api.requestRoute(0, 3200, 3138))
        assert(near(0, anchor.ex, anchor.ey, 3200, 3138, 8), "掃掠帶內的相鄰直線切點不是別條道路")
    end
    local crossing, _, branch = approach({}, {}, record({ 3198, 3100, 3198, 3060 }, "Main"))
    assert(crossing.core.navSetTarget(0, 3200, 3138))
    local junction = assert(crossing.api.requestRoute(0, 3200, 3138))
    assert(not branch(0, junction.ex, junction.ey, 3200, 3138, 8), "同名支路也不能穿過")
    local _, _, turn = approach({}, {}, nil, { 3100, 3100, 3200, 3100, 3300, 3070 })
    assert(not turn(0, 3200, 3100, 3200, 3140, 3), "轉角不能視為同一直路")
    local w, r, ask = approach({}, {})
    local token, _, _, _, phase, rev = w.api.getNavLeg(0)
    local ok, proof = ask(0, 3200, 3100, 3200, 3140, 3)
    assert(r.ey == 3100 and ok and proof, "40 格、未畫道路的純查詢")
    assert(w.api.requestRoute(0, 3200, 3140) == r and w.api.getNavLeg(0) == token
        and phase == "navigating" and w.api.getNavItinerary(0).revision == rev, "不改快取、站點、到站或版本")
    for _, pad in ipairs({ 0, -1, 8.1, 0/0, math.huge, "3" }) do
        assert(not ask(0, 3200, 3100, 3200, 3140, pad))
    end
    assert(not ask(1, 3200, 3100, 3200, 3140, 3) and not ask(0, 3201, 3100, 3200, 3140, 3))
    assert(not ask(0, 3200, 3100, 3200, 3139, 3) and not ask(0, 3200, 3100, 3200, 3140, 4, proof))
    assert(not ask(0, 3200, 3100, 3200, 3140, 3, {}))
    w.core.roadsReady = function() return false end
    assert(not ask(0, 3200, 3100, 3200, 3140, 3) and not ask(0, 3200, 3100, 3200, 3140, 3, proof),
        "道路未就緒時首查與既有憑據都不放行")
    w.core.roadsReady = function() return true end
    w.api.requestRoute(0, 3300, 3100)
    assert(not ask(0, 3200, 3100, 3200, 3140, 3) and ask(0, 3200, 3100, 3200, 3140, 3, proof),
        "同站重算仍可用原錨，新的查詢不能借別人的快取")
    w.change({})
    assert(not ask(0, 3200, 3100, 3200, 3140, 3, proof), "異動當下就失效，不等防抖")
    local g = w.graph()
    w.clock = w.clock + 1000
    assert(w.wait(function() return w.graph() ~= g end))
    w.api.requestRoute(0, 3200, 3140)
    assert(not ask(0, 3200, 3100, 3200, 3140, 3, proof), "換圖後原憑據不能復活")
    local _, fresh = ask(0, 3200, 3100, 3200, 3140, 3)
    assert(fresh and w.core.navSetTarget(0, 3200, 3140))
    assert(not ask(0, 3200, 3100, 3200, 3140, 3, fresh), "同座標新站也要重驗")
    assert(w.core.navSetTarget(0, 3200, 3141))
    w.api.requestRoute(0, 3200, 3141)
    assert(not ask(0, 3200, 3100, 3200, 3141, 3), "超過 40 格不放行")
    for _, e in ipairs({ "snap", "free" }) do
        local half = road({ 3200, 3100, 3200, 3125 }, { ends = { "snap", e } })
        local _, endAt, check = approach({ half }, { { road = half.road, enabled = true } })
        assert(endAt.ey == 3125 and check(0, 3200, 3125, 3200, 3140, 3) == (e == "snap"),
            "已沿連通車道開到半途，只有非 free 的盡頭可續行")
    end
    local unpinned = road({ 3200, 3100, 3200, 3125 }, { ends = { "free", "snap" } })
    local _, coincident, noEntry = approach({ unpinned }, { { road = unpinned.road, enabled = true } })
    assert(coincident.ey == 3125 and not noEntry(0, 3200, 3125, 3200, 3140, 3), "free 端恰與中線重合也不自動續行")
    for _, y in ipairs({ 3100, 3104.5, 3105.5 }) do
        local half = road({ 3200, y, 3200, 3125 })
        local visible = { { road = half.road, enabled = true } }
        local _, endAt, check = approach({ half }, visible)
        assert(endAt.ey == 3125 and check(0, 3200, 3125, 3200, 3140, 6), "入口吸到主路後仍能辨認原稿末端")
        local _, mid, again = approach({ half }, visible, nil, nil, 3112)
        assert(mid.ey == 3125 and again(0, 3200, 3125, 3200, 3140, 6), "重算只剩車道仍能證明入口連通")
    end
    local alone = road({ 3200, 3110, 3200, 3125 })
    local private = road({ 3200, 3100, 3200, 3110 }, { mask = 2 })
    for _, list in ipairs({ { alone }, { alone, private } }) do
        local _, mid, check = approach(list, { { road = alone.road, enabled = true } }, nil, nil, 3112)
        assert(mid.ey == 3125 and not check(0, 3200, 3125, 3200, 3140, 3), "孤島或借別人的入口都不放行")
    end
    local island = road({ 3200, 3110, 3200, 3140 })
    local _, stopped, disconnected = approach({ island }, { { road = island.road, enabled = true } })
    assert(stopped.ey == 3100 and not disconnected(0, 3200, 3100, 3200, 3140, 3), "不得穿過孤島")
    local blocked = { { road = road({ 3150, 3120, 3250, 3120 }).road, enabled = false } }
    local _, _, disabled = approach({}, blocked)
    assert(not disabled(0, 3200, 3100, 3200, 3140, 3), "停用道路中間相交也擋")
    local _, _, parallel = approach({}, {}, record({ 3206, 3115, 3206, 3155 }, "Side"))
    assert(parallel(0, 3200, 3100, 3200, 3140, 3) and not parallel(0, 3200, 3100, 3200, 3140, 4),
        "平行道路看路幅加車身半徑")
end

print("test_nav_custom_roads: OK")
