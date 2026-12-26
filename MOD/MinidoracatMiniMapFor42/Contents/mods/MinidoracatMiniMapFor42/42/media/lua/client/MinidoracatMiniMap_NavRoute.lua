-- MinidoracatMiniMap_NavRoute.lua
-- 本檔範圍：導航目標的「沿道路路線」引擎（0.17.0）——自官方街道資料建路網圖、
-- A* 尋路、偏航追蹤、雙表面（小地圖/世界地圖）路線繪製。完全自製，不依賴任何
-- 第三方 MOD；資料源只用引擎已載入的 streets.xml（42.20.0 官方 Lua API）。
-- 與主檔分工：行程權威狀態全在 _Itinerary（站點、順序、目前站、進度、持久化），
-- Core.navGetTarget 提供「目前活動站」投影；本檔不讀寫行程權威，只把「玩家→
-- 目標」的直線升級為路線多段線，畫在旗標之下（主檔 drawNavTargets 開頭呼叫
-- Core.drawNavRoute），另算剩餘行程的分段預覽（多站行程預設自動啟用，
-- navSetPreview 可手動開關，navPreviewState 讀狀態；
-- 自有快取不碰活動段）。ensureRoute 每幀比對 target 座標與
-- route 錨點；活動站更換或取消另由 navInvalidateRoute 立即清快取。
-- 狀態變更只走非繪製路徑：活動段確定無路／引擎失敗由 OnTick 的維護（或 addon
-- 查詢面）以 Core.navRouteResult 通知一次，繪製幀永不通知；預覽自身的失敗
-- 只標預覽狀態，不動行程。
-- 拆檔緣由：主檔 Kahlua 主 chunk locvar 貼 200 上限（同 _Settings/_WorldMapNav）；
-- 載入序＝同目錄字母序，本檔在主檔後（'.' < '_'）、_Settings/_WorldMapNav 前，
-- 只讀主檔一次性賦值的穩定引用。
--
-- ## API 出處（42.20.3 snapshot；家規：每個 PZ 呼叫都要有出處）
-- - mapAPI:getStreetsAPI()：UIWorldMapV3.java:111；原版用例 ISMapDefinitions.lua:33-49
-- - streetsAPI:getStreetDataByRelativeFileName(rel)：WorldMapStreetsV1.java:39-41
--   （曝露 UIWorldMap.java:539；rel 與加入字串同構，equalsIgnoreCase 比對
--   WorldMap.java:230-236）；getStreetDataCount/getStreetDataByIndex：
--   WorldMapStreetsV1.java:31-37（byIndex 兜底遍歷未知來源容器）
-- - 不呼叫 addStreetData/clearStreetData：小地圖（InitPlayer）與世界地圖（每次
--   ShowWorldMap）的街道皆由主檔 ensureStreetData 補載（count>0 跳過）；
--   clearStreetData 會走 combinedStreets.clear()——
--   WorldMapStreets.clear 不清 StreetLookup 空間索引、42.20.3 起 ObjectPool
--   上限 1024 < 官方 1098 條（WorldMap.java:241-248、WorldMapStreets.java:433-437；
--   LangFor42 AGENTS.md 實證幽靈殘留），本檔對任何實例全程唯讀
-- - global getStreets(data) → List<WorldMapStreet>：LuaManager.java:12542-12548
--   （42.20.0 新增；42.19 無此 API，versionMin=42.20.1 已守住下限）
-- - WorldMapStreet 曝露：LuaManager.java:2426（42.20.0 新增）；本檔只用其自身
--   宣告方法 getNumPoints/getPointX/getPointY/getUntranslatedText（WorldMapStreet.java；
--   42.21 起 getTranslatedText 會經 Translator，debug 加前綴，不能當原名）
--   ——不碰 getPoints()：StreetPoints 繼承的 TFloatArrayList 未曝露，繼承方法
--   在 Lua 不保證可用（claude review）
-- - getStreets 回每檔未裁切的原始街道；引擎另以 initObscuredCells →
--   clipToObscuredCells 裁成 splitStreets，combine 才複製到繪圖容器
--   （WorldMapStreets.java:155-175/419-431、WorldMapStreet.java:565-621）。
--   本檔只裁自己的路網，覆蓋判定對齊 MapFiles.hasCell300（見 makeWinnerOf）。
-- - fileExists：LuaManager.java:5553-5560；getTimestampMs：LuaManager.java:9267-9274
-- - worldToUIX/worldToUIY/drawLine 參數序：沿主檔已驗證用法（drawNavIndicator）
--
-- ## 演算法與效能（使用者要求：注意占用與效率）
-- - 全程惰性：不設導航目標＝零成本（不抽取、不建圖、OnTick O(1) 早退）。
-- - 抽取（一次性，OnTick 分幀 48 街/tick）：~1100 街 4539 點的跨界呼叫 ~15k 次
--   同步做＝數十 ms > 16.7ms 幀預算會掉幀（codex review），分幀後 ~23 tick
--   （<0.5s）完成；kickEngine 同步部分只做容器蒐集（輕）。
-- - 建圖（一次性，OnTick 分幀）：cell gate 預切 → 段對交點/T 字投影（64 格
--   spatial bucket，桶內配對、桶內游標＝budget 硬上限）→ 吸附鏈共同根解析
--   → 切割成節點/邊（座標量化 join）→ 自訂道路鏈（給 A* 跳過鏈中間點）。
--   每 tick 固定操作預算（STEP_BUDGET），諾克斯郡 60fps 下 1~3 秒完成，不卡渲染幀（對比：Navigator 在
--   OnGameStart 同步全算，是其負評「黑屏/卡頓」主因）。Real USA（1.1 萬條街、5.5 萬段）約 2,300 tick（60fps 約
--   40 秒），每 tick 中位 1–12 ms；大表擴容時偶有一次 40–130 ms（Kahlua 離線量測，2026-11-08）。
-- - 尋路（設目標/偏航重算時）：A* 二元堆，工作區放在每次查詢自己的表（路網唯讀，查詢可暫停）；
--   節點以整數索引、鄰接用扁平陣列（SoA）——避開 Kahlua 字串 key/巢狀表開銷。
--   ~4k 節點毫秒級。起/終各 2 snap 候選（一次多源多終點 A*），總代價含 approach×3
--   加權（off-road 一格計三格，防「穿荒地到孤島短段」退化路線）。
--   大路網（Real USA 8.5 萬節點）：建圖時標連通分量（起訖不同塊直接無路）、啟用後背景建 ALT 地標、
--   長程查詢分幀（ensureRoute／queryTick），算完前沿用舊線；深野外 snap 走 512 格粗格索引。
-- - 每幀：行進進度增量投影（±12 段窗，O(25) 投影）；繪製單輪投影供雙 pass
--   共用＋世界視窗 bbox 段剔除＋ppu 抽樣（~3px 一點）＋主檔零配置 clipSegment。
--
-- ## 連接規則（vanilla 資料實測定案：61 端點 join / 39 T 字 / 153 中段 X 交叉）
-- - 鐵路整條剔除：英文子串 Railroad／Branch Line ∪ vanilla 10 條鐵路首點幾何簽名（街名翻譯
--   MOD 下譯名無 "Railroad"、而中文另有「鐵路街」類真街道不可比詞——幾何
--   簽名兩者皆解）。不做鐵路導航，同時消滅鐵路×道路的立體交叉錯連。
-- - 端點量化 join（0.5 格）＋端點吸附（T 字 1.5 格/端點合流 1 格，單向往小
--   key 根）＋中段 X 交叉切割全連（交點用 pair-time 世界座標，兩段共享同一
--   節點）：Muldraugh 棋盤市區的連通主力是 X 交叉，不連＝市區癱瘓。
-- - 已知限制：streets.xml 無 Z 資料，真高架跨越（PZ 地圖罕見）會錯連平面
--   路口；非英文命名的地圖 MOD 自帶鐵路會漏剔。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

local getBoolOption = Core.getBoolOption

local STEP_BUDGET = 900       -- 每 tick 建圖操作預算（實測校準點，見檔頭效能節）
-- 偏航距（格）：超過即重算。舊值 28 是純視覺容差，對 nav API 消費者（AutoDrive）
-- 是實害——route 首點是「重算當下」的 snap 投影點，快取沿用期間玩家可以離首點
-- 28 格還拿到舊線；小地圖靠 progressIdx/progX/progY 裁切藏住，addon 拿到的是
-- 未裁切本體，等於被要求先越野 28 格回到舊錨（2026-09-01 實測：車在
-- (10716,9756)、舊線首點 (10716,9737)，第一段直接斜穿房屋柵欄）。12＝最寬車道
-- 半寬 4＋路肩/人行道 ATTACH_SLACK 4.5 再留餘裕，越野接線壓在一個路幅內
local DEVIATION_DIST = 12
local REBUILD_COOLDOWN_MS = 3000
local REBUILD_MOVE_DIST = 8   -- 偏航重算的最小位移（格）：原地重算必得同一條線
                              -- （snap 只看座標），只是白燒 A* 又換掉 table
                              -- identity。冷卻到期就重跑會讓深野外（首點必遠、
                              -- 偏航恆成立）每 3s 產一條幾何相同的新表
local NOROAD_RETRY_DIST = 64  -- 無路狀態下玩家位移超過此距才重試
-- 大路網（Real USA 這類超大世界，2026-11 起）：節點數到這個量級才在背景建 ALT 地標、路線查詢才分幀
-- （諾克斯郡 5,563 節點，照舊同步一次算完）。工作量單位見 NavCore.newQuery；Kahlua 每單位約 5–7 µs。
local LARGE_GRAPH_NODES = 20000
local QUERY_SYNC_WORK = 2000  -- 發出查詢的那一幀先算這麼多（約 10–15 ms），沒算完的交給 OnTick 分幀
local QUERY_TICK_WORK = 600   -- 每 tick 推進背景查詢的總工作量（約 3–4 ms）

--------------------------------------------------------------------------------
-- 純演算法核心（離線可測區段：scripts/test_nav_route.lua 抽取本區＋stub 跑）。
-- 區內只用標準 Lua——無任何 PZ API，winnerOf 由外部注入。
--------------------------------------------------------------------------------
-- test:navroute-core:start
local NavCore = {}

local floor, sqrt, huge = math.floor, math.sqrt, math.huge

-- 核心常數（置於 test 區段內＝離線測試與遊戲共用同一份，零漂移）
local STREET_CELL = 300       -- 街道覆蓋格：WorldMapStreet.java:593-598
local LOT_CELL = 256          -- 實體地塊格；轉換契約 MapFiles.java:120-134
local BUCKET = 64             -- 空間索引桶邊長（世界格）
local SNAP_COARSE = 8         -- nearestSnap 粗索引一格＝8×8 個 bucket（512 格）
local JOIN_INV = 2            -- 節點量化倒數（1/2＝0.5 格精度）
local DEFAULT_HALFW = 2.5     -- width 缺值時的半寬（vanilla 常見 width=5）
local ATTACH_SLACK = 4.5      -- 半寬和之外的路口間隙容差（格）：涵蓋人行道與
                              -- 雙線公路中央分隔帶——vanilla 分隔帶公路畫成兩條
                              -- 平行 polyline（實測 KY-841/KY-1394 走廊雙線中心
                              -- 距 10 格），支路端點只畫到近側線，0.5 格餘裕會讓
                              -- 兩線互不通、A* 繞行 800 格到西端迴轉頭折返（MP
                              -- 實測繞遠根因之二，離線 repro ratio 8.94）。誤連
                              -- 幾何下限：兩街中心距 < 半寬和+4.5 時路緣間隙
                              -- < 4.5 格，塞不下建築，「可通行」語義成立
local CUSTOM_SLACK = 1.0      -- 有一邊是自訂道路時取代 ATTACH_SLACK：玩家畫的線不靠人行道／分隔帶
                              -- 間隙猜連通，只接貼著路緣（1 格內）的端點（設計稿 1.2）
local CUT_MERGE = 0.25        -- 同段切割點合併距（格）
local ATTACH_END = 1.0        -- 投影點併入彼段端點的世界距（格）——同路口語義
local KEEP_END_LAT = 1.0      -- 端點被吸附橫向拖達此距（格）＝原端點留在原線上，另接短接線到吸附點
local SNAP_RING = { 16, 48, 96, 160 } -- snap 擴圈搜尋半徑（格）
local PROGRESS_WINDOW = 12    -- 偏航增量投影的段窗口（±）
local MAX_POINTS_PER_STREET = 4096
local MAX_SEGMENT_LENGTH = 16384
local MAX_STREETS = 65536
local MAX_WIDTH = 64
local MIN_WORLD_COORD = -32768
-- 超大世界（Real USA 120,832×77,824 格）在範圍內並留兩倍餘裕；quantKey 的 y 欄寬（QUANT_SPAN）依這個範圍算
local MAX_WORLD_COORD = 262143.5
local MAX_GATE_SEGMENTS = 262143 -- official=6k、Real USA 68,695；seenPair／EP_PAIR_BASE 的數字 key 依它算
local EP_PAIR_BASE = (MAX_GATE_SEGMENTS + 1) * 2 -- 每段至多兩個端點，無向pair key不碰撞
local MAX_GRAPH_NODES = 262143 -- official=5.6k、Real USA 84,742；邊 key＝lo*(上限+1)+hi
local MAX_PAIR_WORK = 100000 -- 外框預篩後：官方=2730、自訂道路 6000 段密集＝16586、Real USA 30327；>3x headroom
local MAX_PAIR_SCAN_WORK = 12000000 -- 官方=43645、自訂道路 6000 段密集＝2.24M（test 甲十三）、Real USA 4.37M；>2.5x
local MAX_CUT_RECORDS = 131072 -- official=1917、Real USA 62035；>2x headroom
local MAX_CUTS_PER_SEGMENT = 128 -- official max=22、Real USA 33；>3x headroom
local MAX_EP_MOVES = 65536    -- official=1779、Real USA 19108；>3x headroom
local MAX_BUCKET_REFERENCES = 2097152 -- official=22453、Real USA 992697；>2x headroom
local MAX_STREET_CONTAINERS = 1024
local MAX_PROCESSED_STREETS = 65536
local MAX_STREET_NAME_LENGTH = 1024
local MAX_SEARCH_NAME_CHARS = 1000000
local MAX_RAW_SEGMENTS = 131072 -- official=6k、Real USA 54,648；自訂道路另有自己的段數預算（_Roads BUDGET）
local MAX_EXTRACT_POINTS = MAX_RAW_SEGMENTS * 8 -- 包含認證時讀取、最後被去重的點
-- 單次查詢工作量上限的下限；大路網按節點＋邊數放寬（NavCore.newQuery）。超過＝這次查詢無路（noroad），不停用引擎
local MAX_QUERY_WORK = 250000

local function dist2(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    return dx * dx + dy * dy
end

-- 點到線段投影：回 (距離平方, t, 投影點 x, y)
local function projPointSeg(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = 0
    if l2 > 1e-12 then
        t = ((px - ax) * dx + (py - ay) * dy) / l2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local qx, qy = ax + t * dx, ay + t * dy
    return dist2(px, py, qx, qy), t, qx, qy
end

-- 線段交點（t,u ∈ [0,1]，平行含共線＝nil：共線重複段不產交點，重複邊由建圖
-- 去重吸收）。端點觸碰也回切點：t≈0/1 的切割由 stepCut 的 CUT_MERGE 門檻自然
-- 併入端點節點——不用比例邊距（比例對長段是 10 格級盲區：500 格段的 2%＝10
-- 格，近端真交叉會被漏切，codex review）
local function segCross(ax, ay, bx, by, cx, cy, dx2, dy2)
    local rx, ry = bx - ax, by - ay
    local sx, sy = dx2 - cx, dy2 - cy
    local den = rx * sy - ry * sx
    if den > -1e-9 and den < 1e-9 then return nil end
    local qpx, qpy = cx - ax, cy - ay
    local t = (qpx * sy - qpy * sx) / den
    local u = (qpx * ry - qpy * rx) / den
    if t >= -1e-9 and t <= 1 + 1e-9 and u >= -1e-9 and u <= 1 + 1e-9 then
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        if u < 0 then u = 0 elseif u > 1 then u = 1 end
        return t, u
    end
    return nil
end

local BKOFF = 8192 -- bucket 座標偏移：負世界座標地圖包合法（grok review），偏移後恆正無碰撞
local function bucketKey(bx, by)
    return (bx + BKOFF) * 100000 + (by + BKOFF) -- max ~1.6e9 < 2^53 精度
end

-- 段 bbox 的 bucket 範圍（pad＝外擴格數）。回傳範圍由呼叫端內聯迴圈——
-- 不用回呼閉包：建圖期每段一個閉包物件是萬級無謂配置（claude review）
local function bucketRange(x1, y1, x2, y2, pad)
    local lox, hix = x1, x2
    if lox > hix then lox, hix = hix, lox end
    local loy, hiy = y1, y2
    if loy > hiy then loy, hiy = hiy, loy end
    return floor((lox - pad) / BUCKET), floor((hix + pad) / BUCKET),
        floor((loy - pad) / BUCKET), floor((hiy + pad) / BUCKET)
end

-- 收集線段跨 300 格街道覆蓋邊界的 t 值（升冪、含 0/1 端），供 gate 預切
local function cellBoundaryTs(x1, y1, x2, y2, out)
    local n = 0
    out[1] = 0
    n = 1
    local dx, dy = x2 - x1, y2 - y1
    if dx > 1e-9 or dx < -1e-9 then
        local lo, hi = x1, x2
        if lo > hi then lo, hi = hi, lo end
        for k = floor(lo / STREET_CELL) + 1, floor(hi / STREET_CELL) do
            n = n + 1
            out[n] = (k * STREET_CELL - x1) / dx
        end
    end
    if dy > 1e-9 or dy < -1e-9 then
        local lo, hi = y1, y2
        if lo > hi then lo, hi = hi, lo end
        for k = floor(lo / STREET_CELL) + 1, floor(hi / STREET_CELL) do
            n = n + 1
            out[n] = (k * STREET_CELL - y1) / dy
        end
    end
    n = n + 1
    out[n] = 1
    -- 小陣列插入排序（cell 邊界切點通常 0~3 個）
    for i = 2, n do
        local v = out[i]
        local j = i - 1
        while j >= 1 and out[j] > v do
            out[j + 1] = out[j]
            j = j - 1
        end
        out[j + 1] = v
    end
    return n
end

-- 原版補丁身分以完整 q2 幾何與路寬認證，不依賴街名或翻譯包 ID。
-- 純載體在抽取去重前逐容器認證；canonicalSrc 只決定補丁／實體覆蓋，
-- src 仍保留原始載入來源。未認證的 nil 來源不能湊聯集套用官方補丁。
local function validWidth(value)
    return type(value) == "number" and value == value and value >= 1
        and value <= MAX_WIDTH
end

local function validSurface(value)
    return value == "paved" or value == "gravel" or value == "dirt"
        or value == "unknown"
end

local function validStreetPoints(pts)
    if type(pts) ~= "table" or #pts < 4 or #pts % 2 ~= 0
        or #pts / 2 > MAX_POINTS_PER_STREET
    then
        return false
    end
    local limit2 = MAX_SEGMENT_LENGTH * MAX_SEGMENT_LENGTH
    for i = 1, #pts do
        local value = pts[i]
        if type(value) ~= "number" or value ~= value or value <= -huge or value >= huge
            or value < MIN_WORLD_COORD or value > MAX_WORLD_COORD
        then
            return false
        end
    end
    for i = 1, #pts - 2, 2 do
        if dist2(pts[i], pts[i + 1], pts[i + 2], pts[i + 3]) > limit2 then
            return false
        end
    end
    return true
end

local function geometryKey(pts)
    if not validStreetPoints(pts) then return nil end
    local parts = { floor(#pts / 2) }
    for i = 1, #pts do
        parts[i + 1] = floor(pts[i] * 2 + 0.5)
    end
    return table.concat(parts, ":", 1, #pts + 1)
end

local function fingerprintOf(pts, width)
    if not validWidth(width) then return nil end
    local geometry = geometryKey(pts)
    if not geometry then return nil end
    return geometry .. "|w:" .. floor(width * 2 + 0.5)
end

local function fingerprintKey(street)
    return fingerprintOf(street.pts, street.width)
end

local function segmentId(compact, segIndex)
    if type(compact) ~= "string" or compact == "" then return nil end
    return compact .. ":" .. segIndex
end

local function cloneStreet(street)
    local pts = street.pts
    if not validStreetPoints(pts) then return nil, "bad street geometry" end
    local baseWidth = validWidth(street.width) and street.width or DEFAULT_HALFW * 2
    local copy = {
        name = type(street.name) == "string" and street.name or "",
        originalName = street.originalName,
        src = street.src, width = street.width, pts = pts,
        canonicalSrc = street.canonicalSrc,
        repairIndex = street.repairIndex, noJunction = street.noJunction,
        searchable = street.searchable, twins = street.twins, kin = street.kin,
        segRemoved = {}, segWidth = {}, segSurface = {},
    }
    local segRemoved, segWidth, segSurface =
        street.segRemoved, street.segWidth, street.segSurface
    for i = 1, #pts / 2 - 1 do
        local width = segWidth and segWidth[i] or baseWidth
        local surface = segSurface and segSurface[i] or "unknown"
        copy.segRemoved[i] = (segRemoved and segRemoved[i]) == true
        copy.segWidth[i] = validWidth(width) and width or DEFAULT_HALFW * 2
        copy.segSurface[i] = validSurface(surface) and surface or "unknown"
    end
    return copy
end

local function registerSegments(street, compact, lookup)
    for i = 1, #street.pts / 2 - 1 do
        local id = segmentId(compact, i - 1)
        if lookup[id] then return false, "duplicate segment identity" end
        lookup[id] = { street = street, index = i }
    end
    return true
end

local function validCount(value)
    return type(value) == "number" and value >= 0 and value % 1 == 0
end

local function exactArray(values, count)
    if type(values) ~= "table" then return false end
    local seen = 0
    for key in pairs(values) do
        if type(key) ~= "number" or key < 1 or key > count or key % 1 ~= 0 then
            return false
        end
        seen = seen + 1
    end
    if seen ~= count then return false end
    for i = 1, count do
        if values[i] == nil then return false end
    end
    return true
end

-- 帶 name 的 add/bridge＝接手整條被取代官方街的搜尋（generator 保證 name 是官方原街名）：
-- 與抽取同一規則，displayName(原名, 官方目錄) 給顯示名，原名留 originalName 供英文查詢。
local function stagePatchStreet(staged, lookup, op, operationIds, targetLow, officialDir, displayName)
    if type(op) ~= "table" or type(op.id) ~= "string" or op.id == ""
        or operationIds[op.id]
    then
        return false, "duplicate or invalid add/bridge id"
    end
    operationIds[op.id] = true
    local geometry = geometryKey(op.pts)
    if not geometry or type(op.src) ~= "string" or op.src == ""
        or not validWidth(op.width) or not validSurface(op.surface)
    then
        return false, "invalid add/bridge evidence"
    end
    local searchable = op.searchable
    if type(searchable) ~= "boolean" then return false, "invalid add/bridge searchable" end
    if op.name ~= nil and (type(op.name) ~= "string" or #op.name > MAX_STREET_NAME_LENGTH) then
        return false, "invalid add/bridge name"
    end
    local originalName = type(op.name) == "string" and op.name or ""
    local name = originalName
    if name ~= "" and displayName then
        local shown = displayName(originalName, officialDir)
        if type(shown) == "string" and shown ~= "" then name = shown end
    end
    local street = {
        name = name, originalName = name ~= originalName and originalName or nil,
        src = op.src, width = op.width, pts = op.pts, searchable = searchable,
        canonicalSrc = op.src:lower() == targetLow and officialDir or nil,
        segRemoved = {}, segWidth = {}, segSurface = {},
    }
    for i = 1, #op.pts / 2 - 1 do
        street.segRemoved[i] = false
        street.segWidth[i] = op.width
        street.segSurface[i] = op.surface
    end
    local ok, err = registerSegments(street, "add:" .. op.id, lookup)
    if not ok then return false, err end
    staged[#staged + 1] = street
    return true
end

-- 完整 preflight 後才替換 streets 的數字槽：fingerprint、所有 operation 引用、
-- remove→width/surface overrides→add→bridge；任一衝突時原 ex.out 一格都不動。
-- 相同 tag 重入直接成功且不重複 append；不同 patch 疊套 fail closed。
-- displayName（選用）：fn(原街名, 官方目錄) → 顯示名；給帶 name 的 add/bridge 翻譯用。
function NavCore.applyRoadPatches(streets, patch, officialDir, displayName)
    if type(streets) ~= "table" or type(patch) ~= "table"
        or patch.schemaVersion ~= 1 or type(patch.tag) ~= "string"
        or type(patch.targetSrc) ~= "string" or type(patch.geometrySet) ~= "table"
        or not validCount(patch.geometryCount)
    then
        return false, "invalid patch header"
    end
    local targetLow = patch.targetSrc:lower()
    officialDir = officialDir or patch.targetSrc
    if type(officialDir) ~= "string" or officialDir:lower() ~= targetLow then
        return false, "invalid canonical source"
    end
    if streets._roadPatchTag then
        if streets._roadPatchTag == patch.tag then return true, "already" end
        return false, "different patch already applied"
    end
    local expectedCount, compactSeen = 0, {}
    for fingerprint, compact in pairs(patch.geometrySet) do
        if type(fingerprint) ~= "string" or type(compact) ~= "string" or compact == ""
            or compactSeen[compact]
        then
            return false, "invalid geometry set"
        end
        compactSeen[compact] = true
        expectedCount = expectedCount + 1
    end
    if expectedCount ~= patch.geometryCount or #streets > MAX_STREETS then
        return false, "invalid geometry set"
    end
    local staged, lookup, targetSeen = {}, {}, {}
    local targetCount = 0
    for i = 1, #streets do
        local original = streets[i]
        if (original.canonicalSrc or original.src) == officialDir then
            local fingerprint = fingerprintKey(original)
            local compact = fingerprint and patch.geometrySet[fingerprint] or nil
            if compact and not targetSeen[fingerprint] then
                local copy, cloneErr = cloneStreet(original)
                if not copy then return false, cloneErr end
                targetSeen[fingerprint] = true
                targetCount = targetCount + 1
                local ok, err = registerSegments(copy, compact, lookup)
                if not ok then return false, err end
                staged[i] = copy
            else
                return false, "fingerprint mismatch"
            end
        else
            staged[i] = original -- 非 target 不配置 metadata/ID；builder 自行驗 raw
        end
    end
    if targetCount == 0 and patch.geometryCount > 0 then return false, "no certified vanilla source" end
    if targetCount ~= patch.geometryCount then return false, "fingerprint mismatch" end

    local removeCount = patch.removeCount or 0
    local addCount = patch.addCount or 0
    local bridgeCount = patch.bridgeCount or 0
    local widthCount = patch.widthCount or 0
    local surfaceCount = patch.surfaceCount or 0
    if not validCount(removeCount) or not validCount(addCount)
        or not validCount(bridgeCount) or not validCount(widthCount)
        or not validCount(surfaceCount)
    then
        return false, "invalid patch counts"
    end
    if not exactArray(patch.remove, removeCount)
        or not exactArray(patch.width, widthCount)
        or not exactArray(patch.surface, surfaceCount)
        or not exactArray(patch.add, addCount)
        or not exactArray(patch.bridge, bridgeCount)
    then
        return false, "patch count/array mismatch"
    end
    -- 上面的 exactArray 已保證五個陣列都是 dense table（count 為 0 也必須給 {}），
    -- 以下取用不必再 `patch.x and` 兜底。
    local touchedRemove = {}
    for i = 1, removeCount do
        local id = patch.remove[i]
        local hit = type(id) == "string" and lookup[id] or nil
        if not hit or touchedRemove[id] then return false, "remove conflict" end
        touchedRemove[id] = true
        hit.street.segRemoved[hit.index] = true
    end
    local touchedWidth = {}
    for i = 1, widthCount do
        local op = patch.width[i]
        local id = type(op) == "table" and op.id or nil
        local hit = id and lookup[id] or nil
        if not hit or touchedWidth[id] or not validWidth(op.value) then
            return false, "width conflict"
        end
        touchedWidth[id] = true
        hit.street.segWidth[hit.index] = op.value
    end
    local touchedSurface = {}
    for i = 1, surfaceCount do
        local op = patch.surface[i]
        local id = type(op) == "table" and op.id or nil
        local hit = id and lookup[id] or nil
        if not hit or touchedSurface[id] or not validSurface(op.value) then
            return false, "surface conflict"
        end
        touchedSurface[id] = true
        hit.street.segSurface[hit.index] = op.value
    end
    local operationIds = {}
    for i = 1, addCount do
        local ok, err = stagePatchStreet(staged, lookup, patch.add[i], operationIds, targetLow, officialDir,
            displayName)
        if not ok then return false, err end
    end
    for i = 1, bridgeCount do
        local ok, err = stagePatchStreet(staged, lookup, patch.bridge[i], operationIds, targetLow, officialDir,
            displayName)
        if not ok then return false, err end
        staged[#staged].bridge = true -- 建圖時帶到邊上，edgeTravelCost 多算一成（2026-10-20 R6 裁定）
    end

    local oldN = #streets
    for i = 1, #staged do streets[i] = staged[i] end
    for i = #staged + 1, oldN do streets[i] = nil end
    streets._roadPatchTag = patch.tag
    return true, "applied"
end

function NavCore.streetSearchable(street)
    if not street or street.searchable == false then return false end
    local pts = street.pts
    if type(pts) ~= "table" then return false end
    local segRemoved = street.segRemoved
    for i = 1, #pts / 2 - 1 do
        if not segRemoved or segRemoved[i] ~= true then return true end
    end
    return false
end

-- street 在街道格 (cx,cy) 有沒有路。一般街道：自己沒佔這格（nil）或這格就是自己的。
-- twins＝同一條路的各個版本（在 streets 的序號，第一個是原版、其餘是地圖 MOD 帶的副本，見 NavCore.settle），每格只由
-- 一個畫：這格的主人有自己的版本就用它的，否則用原版；原版被第三張圖蓋住時，照舊讓沒佔這格的副本通過（只取第一個）。
-- 選定的版本在這裡被切掉（navCut／RoadPatch remove）就是沒路，別的版本不補。
function NavCore.drawsCell(street, winnerOf, cx, cy, streets)
    if street.twins then
        local owner, free = winnerOf(cx, cy, nil), nil
        for k = 1, #street.twins do
            local other = streets[street.twins[k]]
            local src = other.canonicalSrc or other.src
            if src == owner then return other == street end
            if not free and winnerOf(cx, cy, src) == nil then free = other end
        end
        return free == street
    end
    local source = street.canonicalSrc or street.src
    local winner = winnerOf(cx, cy, source)
    return winner == nil or source == nil or winner == source
end

-- 離 (x,y) 最近的那段：距離平方、段號、最近點；closedOnly＝只看封掉的段。
function NavCore.nearestSeg(street, x, y, closedOnly)
    local pts, removed = street.pts, street.segRemoved
    local best, seg, atX, atY = math.huge, nil, nil, nil
    for i = 1, #pts / 2 - 1 do
        if not closedOnly or removed[i] == true then
            local d2, _, qx, qy = projPointSeg(x, y, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
            if d2 < best then best, seg, atX, atY = d2, i, qx, qy end
        end
    end
    return best, seg, atX, atY
end

-- street 上離 (x,y) 最近的點：距離平方、從路頭量的路長、座標。
function NavCore.pathAt(street, x, y)
    local pts = street.pts
    local d2, seg, qx, qy = NavCore.nearestSeg(street, x, y, false)
    local s = sqrt(dist2(pts[seg * 2 - 1], pts[seg * 2], qx, qy))
    for i = 1, seg - 1 do s = s + sqrt(dist2(pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])) end
    return d2, s, qx, qy
end

-- street 封掉、而且在自己地上的每一截（相連的算同一截）：頭尾座標、長度與起點的路長。legs＝裡面每一段直的（4 格以上）再各算一截
-- （leg）：封路中間有彎時，原版那條走完其中一段再直走，也是把地圖封掉的那一段接回來。只對原版那條這樣看：地圖的路直走過
-- 原版刪掉的彎，是作者改的路，修正前就在畫。
function NavCore.barriers(street, winnerOf, legs)
    local pts, src, ts, out, chain, leg, walked = street.pts, street.canonicalSrc or street.src, {}, {}, nil, nil, 0
    for i = 1, #pts / 2 - 1 do
        local x1, y1, dx, dy = pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1] - pts[i * 2 - 1], pts[i * 2 + 2] - pts[i * 2]
        local long = sqrt(dx * dx + dy * dy)
        for k = 1, cellBoundaryTs(x1, y1, x1 + dx, y1 + dy, ts) - 1 do
            local t0, t1 = ts[k], ts[k + 1]
            local tm = (t0 + t1) * 0.5
            if (t1 - t0) * long <= 1e-9 then -- 重複的點、起點在格線上：零長度，不算
            elseif street.segRemoved[i] ~= true or winnerOf(floor((x1 + dx * tm) / STREET_CELL), floor((y1 + dy * tm) / STREET_CELL), nil) ~= src then
                chain, leg = nil, nil
            else
                if not chain then
                    chain = { x1 = x1 + dx * t0, y1 = y1 + dy * t0, long = 0, s0 = walked + long * t0 }
                    out[#out + 1] = chain
                end
                -- 零碎的小段（不到 4 格）差 10 度內就併，夠長的只接同一直線上的
                if not leg or dx * leg.dx + dy * leg.dy < (leg.long < 4 and long < 4 and 0.985 or 0.999) * long * leg.dLong then
                    leg = { x1 = x1 + dx * t0, y1 = y1 + dy * t0, long = 0, dx = dx, dy = dy, dLong = long, leg = true }
                end
                if legs and leg.long < 4 and leg.long + long * (t1 - t0) >= 4 then out[#out + 1] = leg end
                chain.x2, chain.y2, chain.long = x1 + dx * t1, y1 + dy * t1, chain.long + long * (t1 - t0)
                leg.x2, leg.y2, leg.long = chain.x2, chain.y2, leg.long + long * (t1 - t0)
            end
        end
        walked = walked + long
    end
    return out
end

-- street 從路長 s0 到 s1 是不是一直走在 other 旁邊。沒有那麼長的路就不算。
function NavCore.follows(street, other, tol, s0, s1)
    local pts, walked = street.pts, 0
    for i = 1, #pts / 2 - 1 do
        local x1, y1, dx, dy = pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1] - pts[i * 2 - 1], pts[i * 2 + 2] - pts[i * 2]
        local long = sqrt(dx * dx + dy * dy)
        for s = math.max(s0, walked), math.min(s1, walked + long) do
            local t = long > 0 and (s - walked) / long or 0
            if NavCore.nearestSeg(other, x1 + dx * t, y1 + dy * t, false) > tol * tol then return false end
        end
        walked = walked + long
    end
    return s0 >= 0 and s1 <= walked
end

-- near＝street 離 other 封段夠近的小段。標出 hide＝會把封掉的路接回來的部分：
-- 1. 走完一截封路（barriers）：兩頭都在路邊、中間沒離開，而且順著它的方向走過四分之三，或前後兩倍吸附距離都還和 other
--    走在一起（路障短又斜、有彎時，方向看不準）。leg 要順著走，而且至少一側走在一起，才不是橫越。靠的是折返
--    回來的那一線（髮夾彎、雙線道）不算：順著封段走，在 other 上卻多半倒著走。原版封掉的路繞出去再回來（環路、大彎），地圖的
--    路只是經過頭尾旁邊，也不算（vanilla＝street 是原版那條）。
-- 2. 連續平行（差 10 度內）跟著封掉的路走兩倍吸附距離以上。
-- 其餘照畫：在封段起點附近就轉走（圓角、轉角畫偏幾格）、橫越、從封掉的彎角斜切過去，都是另一條開放的路。
function NavCore.markReopened(street, other, tol, near, ends, vanilla)
    for e = 1, #ends do
        local bar = ends[e]
        local da, a, ax, ay = NavCore.pathAt(street, bar.x1, bar.y1)
        local db, b, bx, by = NavCore.pathAt(street, bar.x2, bar.y2)
        local chord = dist2(bar.x1, bar.y1, bar.x2, bar.y2)
        local ahead = chord > 1e-6 and (bar.x2 - bar.x1) * (bx - ax) + (bar.y2 - bar.y1) * (by - ay) >= 0.75 * chord
        local way, passes, bend, firm = a > b and -1 or 1, false, false, false
        if a > b then a, b = b, a end
        if da <= tol * tol and db <= tol * tol then
            local before, after = NavCore.follows(street, other, tol, a - tol * 2, a), NavCore.follows(street, other, tol, b, b + tol * 2)
            if bar.leg then passes = ahead and (before or after) else passes = ahead or before and after end
            if not vanilla then passes = passes and NavCore.follows(other, street, tol, bar.s0, bar.s0 + bar.long - 1e-6) end
            firm = before and after
            -- 封段是彎角、前後又都沒走在一起：只看頭尾會把斜切過彎角的也當成走完，要再看走向
            bend = chord < 0.8 * bar.long * bar.long and not before and not after
        end
        if passes then
            local long, covered, back, same = b - a, 0, 0, 0
            if long < 1 then a, b = a - 0.5, b + 0.5 end -- 路障和路垂直：兩頭對到同一點，也要切開
            for k = 1, #near do
                local piece, last = near[k], near[k - 1]
                local part = math.max(math.min(piece.s1, b) - math.max(piece.s0, a), 0)
                covered, same = covered + part, same + part * piece.cos
                if last and (piece.at - last.at) * way < -0.5 * (piece.s1 - piece.s0) then back = back + part end
            end
            local all = covered >= long - 0.01 and (not ahead or back * 2 <= covered) and (not bend or same >= 0.8 * covered)
            for k = 1, all and #near or 0 do
                local mid = (near[k].s0 + near[k].s1) * 0.5
                if mid >= a and mid <= b then near[k].hide, near[k].own = true, near[k].own or firm end
            end
        end
    end
    local first = nil
    for k = 1, #near + 1 do
        local piece = near[k]
        if first and not (piece and piece.along and piece.s0 <= near[k - 1].s1 + 1e-6) then -- 不平行了，或離開過
            for q = first, near[k - 1].s1 - near[first].s0 >= tol * 2 and k - 1 or 0 do near[q].hide = true end
            first = nil
        end
        if piece and piece.along then first = first or k end
    end
end

-- 各畫各的版本（kin 相同、不是 twins）：有一版在自己的地上封了一段（地圖的 navCut、原版的 RoadPatch remove），別的版本
-- 不能把它接回來（markReopened）。shut＝有封掉路段的版本；vanilla＝street 是原版那條。回傳要拿掉的部分 { 起段, 起 t, 訖段, 訖 t, ... }。
-- 離封段在這兩條路的吸附距離內才看，每 1 格以內一小段；看封的那一點在誰的地上（路貼著格線走時，兩版會差一格落在線的兩側）；
-- 前後都走在一起的不用再看：路障斜跨格線時，對到的點可能落在線的另一側。
function NavCore.shutParts(street, shut, winnerOf, vanilla)
    local pts, parts = street.pts, {}
    for k = 1, #shut do
        local other = shut[k]
        local src, tol = other.canonicalSrc or other.src, (street.width + other.width) * 0.5 + ATTACH_SLACK
        local near, walked, opts = {}, 0, other.pts
        for i = 1, other ~= street and #pts / 2 - 1 or 0 do
            local x1, y1, dx, dy = pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1] - pts[i * 2 - 1], pts[i * 2 + 2] - pts[i * 2]
            local long = sqrt(dx * dx + dy * dy)
            local far = NavCore.nearestSeg(other, x1 + dx * 0.5, y1 + dy * 0.5, true)
            local steps = sqrt(math.max(far, 0)) - long * 0.5 <= tol and math.max(math.ceil(long), 1) or 0 -- 整段都離封段遠的不用細看
            for q = 1, steps do
                local t0, t1, tm = (q - 1) / steps, q / steps, (q - 0.5) / steps
                local d2, seg, qx, qy = NavCore.nearestSeg(other, x1 + dx * tm, y1 + dy * tm, true)
                if d2 <= tol * tol then
                    -- 最近的那段沒封（髮夾彎隔壁那趟）不算跟著封段走；已經走過封段的頭尾不算平行
                    local anyD2, at = NavCore.pathAt(other, x1 + dx * tm, y1 + dy * tm)
                    local own = winnerOf(floor(qx / STREET_CELL), floor(qy / STREET_CELL), nil) == src
                    local ax, ay, bx, by = opts[seg * 2 - 1], opts[seg * 2], opts[seg * 2 + 1], opts[seg * 2 + 2]
                    local _, t = projPointSeg(x1 + dx * tm, y1 + dy * tm, ax, ay, bx, by)
                    local cos = math.abs(dx * (bx - ax) + dy * (by - ay)) / math.max(1e-9, long * sqrt(dist2(ax, ay, bx, by)))
                    near[#near + 1] = { i = i, t0 = t0, t1 = t1, s0 = walked + t0 * long, s1 = walked + t1 * long, own = own, at = at, cos = cos,
                        along = own and d2 <= anyD2 + 1e-6 and t > 0 and t < 1 and cos >= 0.985 }
                end
            end
            walked = walked + long
        end
        if near[1] then NavCore.markReopened(street, other, tol, near, NavCore.barriers(other, winnerOf, vanilla), vanilla) end
        for q = 1, #near do
            local piece, p = near[q], #parts
            if piece.hide and piece.own and parts[p - 1] == piece.i and parts[p] == piece.t0 then
                parts[p] = piece.t1
            elseif piece.hide and piece.own then
                parts[p + 1], parts[p + 2], parts[p + 3], parts[p + 4] = piece.i, piece.t0, piece.i, piece.t1
            end
        end
    end
    return parts
end

-- 把 shutParts 的部分標成封掉：回傳換了點列的副本（原表留給之後重建），沒有要拿掉的就回原本那條。
function NavCore.hideParts(street, parts)
    if not parts[1] then return street end
    local copy, pts, n = {}, {}, 0
    for key, value in pairs(street) do copy[key] = value end
    copy.pts, copy.segRemoved = pts, {}
    copy.segWidth, copy.segSurface = street.segWidth and {}, street.segSurface and {}
    for i = 1, #street.pts / 2 - 1 do
        local x1, y1, x2, y2 = street.pts[i * 2 - 1], street.pts[i * 2], street.pts[i * 2 + 1], street.pts[i * 2 + 2]
        local t = 0
        while t < 1 do
            local stop, hide = 1, street.segRemoved ~= nil and street.segRemoved[i] == true
            for p = 1, #parts, 4 do
                local from = parts[p] < i and 0 or parts[p] == i and parts[p + 1] or 2
                local to = parts[p + 2] > i and 1 or parts[p + 2] == i and parts[p + 3] or -1
                if from <= t and t < to then
                    hide = true
                    if to < stop then stop = to end
                elseif from > t and from < stop and from < to then
                    stop = from
                end
            end
            n = n + 1
            pts[n * 2 - 1], pts[n * 2] = x1 + (x2 - x1) * t, y1 + (y2 - y1) * t
            copy.segRemoved[n] = hide or nil
            if copy.segWidth then copy.segWidth[n] = street.segWidth[i] end
            if copy.segSurface then copy.segSurface[n] = street.segSurface[i] end
            t = stop
        end
    end
    pts[n * 2 + 1], pts[n * 2 + 2] = street.pts[#street.pts - 1], street.pts[#street.pts]
    return copy
end

-- 地圖擴充包藏原版道路（registerMaps 的 hideVanillaRoads；生效與否由 _StreetData.lua Core.hiddenRoads 判定）。
-- 矩形 r＝{ x1, y1, x2, y2 } 含左上、不含右下。線段在矩形裡的 t 區間，沒有長度回 nil。
function NavCore.rectSpan(r, x1, y1, x2, y2)
    local t0, t1 = 0, 1
    for axis = 1, 2 do
        local a = axis == 1 and x1 or y1
        local d = (axis == 1 and x2 or y2) - a
        local lo, hi = r[axis] - a, r[axis + 2] - a
        if d == 0 then
            if lo > 0 or hi <= 0 then return nil end
        else
            lo, hi = lo / d, hi / d
            if lo > hi then lo, hi = hi, lo end
            if lo > t0 then t0 = lo end
            if hi < t1 then t1 = hi end
        end
    end
    if t1 - t0 <= 1e-9 then return nil end
    return t0, t1
end

-- 點列在這些矩形裡的部分，格式同 shutParts；完全沒碰到回 nil。
-- shortcut: 每一段逐一比每個矩形；同時生效的矩形多到上百塊時再加外框預篩。
function NavCore.rectParts(pts, rects)
    local parts = nil
    for i = 1, #pts / 2 - 1 do
        for k = 1, #rects do
            local t0, t1 = NavCore.rectSpan(rects[k], pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
            if t0 then
                parts = parts or {}
                local n = #parts
                parts[n + 1], parts[n + 2], parts[n + 3], parts[n + 4] = i, t0, i, t1
            end
        end
    end
    return parts
end

-- 拿掉 parts 之後剩下的幾截點列（顯示用，和導航同一份切法）；全部拿掉回空表。
function NavCore.keptPieces(pts, parts)
    local cut, out, piece = NavCore.hideParts({ pts = pts }, parts), {}, nil
    for i = 1, #cut.pts / 2 - 1 do
        if cut.segRemoved[i] then
            piece = nil
        else
            if not piece then
                piece = { cut.pts[i * 2 - 1], cut.pts[i * 2] }
                out[#out + 1] = piece
            end
            piece[#piece + 1], piece[#piece + 2] = cut.pts[i * 2 + 1], cut.pts[i * 2 + 2]
        end
    end
    return out
end

-- 點列與路寬是現行或上一版的原版道路（別張圖整份抄進自己 streets.xml 的、翻譯載體、照抄的補充道路）。
function NavCore.isVanillaRoad(street, patch)
    local key = type(patch) == "table" and fingerprintKey(street)
    return key and (type(patch.geometrySet) == "table" and patch.geometrySet[key] ~= nil
        or type(patch.legacy) == "table" and patch.legacy[key] ~= nil) or false
end

-- 每一列要藏的部分：{ rects＝矩形, count＝幾列, [列序]＝parts }；rects 是 nil 就回 nil。原版那幾列（含認證過的載體、RoadPatch
-- 補的線）碰到就藏，別張圖的列只有照抄原版幾何的才藏：作者改過的路留著。要在 RoadPatch 比對指紋之後算。
function NavCore.hiddenRows(streets, rects, patch)
    if not rects then return nil end
    local out = { rects = rects, count = 0 }
    for i = 1, #streets do
        local street = streets[i]
        local parts = NavCore.rectParts(street.pts, rects)
        if parts and ((street.canonicalSrc or street.src or ""):lower() == "muldraugh, ky" or NavCore.isVanillaRoad(street, patch)) then
            out[i], out.count = parts, out.count + 1
        end
    end
    return out
end

local QOFF = 65536 -- 量化座標偏移：同 BKOFF，負世界座標防碰撞
-- y 欄寬 2^20：座標 [MIN_WORLD_COORD, MAX_WORLD_COORD] 量化加偏移後落在 [0, 589823]，不跨欄；
-- 最大 key 約 6.2e11 < 2^53。key 大小順序＝(x, y) 字典序，與舊乘數 200000 相同（路口決勝不變）
local function quantKey(x, y)
    return (floor(x * JOIN_INV + 0.5) + QOFF) * 1048576 + (floor(y * JOIN_INV + 0.5) + QOFF)
end

-- 藏路的切口（路被矩形切斷的那一點）的量化鍵集合；gateEmit 發出那一段時把它釘住：那裡原本是路的中間，不能去吸旁邊的路，
-- 否則分隔道路的兩個切口會跨分隔帶互接、兩邊切口會接上同一條路而把缺口補回來。別人的路尾可以接過來（tryAttach）。
-- pts＝原點列，parts＝這條路藏掉的部分（矩形裡的頂點也在集合裡，但兩邊都沒有路，不會發出）。
function NavCore.cutEnds(pts, parts)
    local ends = {}
    for k = 1, #parts, 2 do
        local at, t = parts[k] * 2, parts[k + 1]
        local x, y = pts[at - 1], pts[at]
        ends[quantKey(x + (pts[at + 1] - x) * t, y + (pts[at + 2] - y) * t)] = true
    end
    return ends
end

-- 這條接線兩頭都不在矩形裡面、中間卻穿過去：接了會把藏掉的路補回來。一頭在裡面的是作者自己鋪的路，照接；貼著邊走不算。
function NavCore.overHidden(rects, x1, y1, x2, y2)
    for k = 1, #rects do
        local r = rects[k]
        local function inside(x, y) return x > r[1] and x < r[3] and y > r[2] and y < r[4] end
        local t0, t1 = NavCore.rectSpan(r, x1, y1, x2, y2)
        if t0 and not inside(x1, y1) and not inside(x2, y2) then
            local t = (t0 + t1) * 0.5
            if inside(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t) then return true end
        end
    end
    return false
end

-- 第一個實際有路的子段起點；整條都沒路回 nil。streets＝整份街道表，有 twins 的街才用得到。
function NavCore.streetIndexAnchor(street, winnerOf, tsBuf, streets)
    if not NavCore.streetSearchable(street) then return nil end
    local pts, removed = street.pts, street.segRemoved
    local source = street.canonicalSrc or street.src
    for i = 1, #pts / 2 - 1 do
        if not removed or removed[i] ~= true then
            local x1, y1 = pts[i * 2 - 1], pts[i * 2]
            local x2, y2 = pts[i * 2 + 1], pts[i * 2 + 2]
            if not winnerOf or source == nil then return x1, y1 end
            local nts = cellBoundaryTs(x1, y1, x2, y2, tsBuf)
            for k = 1, nts - 1 do
                local t0, t1 = tsBuf[k], tsBuf[k + 1]
                if t1 - t0 > 1e-9 then
                    local tm = (t0 + t1) * 0.5
                    local mx, my = x1 + (x2 - x1) * tm, y1 + (y2 - y1) * tm
                    if NavCore.drawsCell(street, winnerOf, floor(mx / STREET_CELL), floor(my / STREET_CELL), streets) then
                        return x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0
                    end
                end
            end
        end
    end
    return nil
end
-- 建圖狀態機：NavCore.newBuild(streets, winnerOf) → builder；
-- NavCore.step(builder, budget) 推進，回傳 true＝完成（builder.graph 就緒）。
-- streets[i] = { name=街名, src=來源地圖目錄, pts={x1,y1,x2,y2,...} 扁平 }
-- 選用：repairIndex＝這條街套了 addon streetRepairs 第幾號修正（同圖 0-based 序號），
-- noJunction＝{ 同圖序號, ... }（那筆修正的 noJunction）——兩條街不切交點、不互相吸附；
-- twins＝同一條路的各個版本（見 NavCore.drawsCell）；kin＝這條路的原版那條，原版和它的副本相同（見 NavCore.joinCopies），兩者都是 streets 的序號。
-- winnerOf(cx,cy)→dir|nil：cell 勝出地圖目錄；整個參數為 nil＝fail-open 不裁段。
-- hide＝NavCore.hiddenRows 的結果（可省略）。不先寫進 segRemoved：那會被 shutParts 當成地圖封路，連作者改過的路一起拿掉。
function NavCore.newBuild(streets, winnerOf, hide)
    -- （斷口橋接已撤回 2026-08-20：曾以「端點對齊＋距離」合成短街修雙線公路
    -- Z 字，但 vanilla 實測生成 +347 節點——遠超雙線斷口量級，大多是排屋後巷/
    -- 圍籬/河岸的誤接，導錯路實害 > Z 字視覺瑕疵（Z 字路徑合法，只是在公路帶
    -- 內借最近貫穿點多繞幾格）。嚴謹版需驗證「兩端切線同軸＋縫隙內確有橫穿
    -- 道路」才可重做——codex review 裁決）
    -- padTol＝最大「兩路半寬和＋餘裕」：streets.xml 是道路「中心線」，寬路
    -- （vanilla width 5-8）的支路端點停在路緣、距幹道中心線＝半寬（3-4 格）
    -- ——固定 1.5 格容差接不上（MP 實測：白鴿街 w8 端點距麻雀街 w6 中心線
    -- 3 格，整個住宅區懸空 noroad，codex 定位）。吸附容差改 per-pair 半寬和，
    -- 配對 bucket 外擴用全域最大值
    if type(streets) ~= "table" or #streets > MAX_STREETS then
        error("street count limit exceeded")
    end
    local rawSegments = 0
    for i = 1, #streets do
        local street = streets[i]
        if not validStreetPoints(street.pts)
            or (street.width ~= nil and not validWidth(street.width))
        then
            error("invalid street geometry/width")
        end
        rawSegments = rawSegments + #street.pts / 2 - 1
        if rawSegments > MAX_RAW_SEGMENTS then error("raw segment limit exceeded") end
        if street.segWidth then
            for si = 1, #street.pts / 2 - 1 do
                if street.segWidth[si] ~= nil and not validWidth(street.segWidth[si]) then
                    error("invalid segment width")
                end
            end
        end
    end
    local maxHalf, hasKin, shut = DEFAULT_HALFW, false, {}
    for i = 1, #streets do
        local street = streets[i]
        local segRemoved, segWidth = street.segRemoved, street.segWidth
        if street.kin then
            hasKin = true
            for si = 1, segRemoved and #street.pts / 2 - 1 or 0 do
                if segRemoved[si] == true then -- 有封掉路段的版本，見 NavCore.shutParts
                    shut[street.kin] = shut[street.kin] or {}
                    table.insert(shut[street.kin], street)
                    break
                end
            end
        end
        for si = 1, #street.pts / 2 - 1 do
            if not segRemoved or segRemoved[si] ~= true then
                local wd = segWidth and segWidth[si] or street.width
                if validWidth(wd) then
                    local half = wd * 0.5
                    if half > maxHalf then maxHalf = half end
                end
            end
        end
    end
    -- noJunction：一邊列了另一邊就生效（不必對稱），但兩條街都要有相符的修正（repairIndex）——
    -- 對方沒有 pin，上游一改序號就會指到別條街；找不到的照舊相通，計數給呼叫端 log。
    -- 量化點完全相同的共用端點仍是同一節點（gateEmit），不在這裡拆。沒人用時不配置。
    local noJunction, byIndex, noJunctionMissing = nil, nil, 0
    for i = 1, #streets do
        local list, src = streets[i].noJunction, streets[i].src
        if type(list) == "table" and type(src) == "string" and streets[i].repairIndex ~= nil then
            if not byIndex then
                noJunction, byIndex = {}, {}
                for k = 1, #streets do
                    local s = streets[k]
                    if s.repairIndex ~= nil and type(s.src) == "string" then
                        byIndex[s.src] = byIndex[s.src] or {}
                        byIndex[s.src][s.repairIndex] = k
                    end
                end
            end
            for n = 1, #list do
                local j = byIndex[src][list[n]]
                if j and j ~= i then
                    noJunction[i] = noJunction[i] or {}
                    noJunction[j] = noJunction[j] or {}
                    noJunction[i][j], noJunction[j][i] = true, true
                else
                    noJunctionMissing = noJunctionMissing + 1
                end
            end
        end
    end
    local drawn = streets
    for i = 1, (winnerOf and hasKin or hide) and #streets or 0 do
        local street = streets[i]
        local cut = hide and hide[i]
        local parts = cut
        if winnerOf and street.kin and not street.twins and shut[street.kin] then
            parts = NavCore.shutParts(street, shut[street.kin], winnerOf, street.kin == i)
            for k = 1, cut and #cut or 0 do parts[#parts + 1] = cut[k] end
        end
        if parts then
            local hidden = NavCore.hideParts(street, parts)
            if hidden ~= street then
                if drawn == streets then
                    drawn = {}
                    for k = 1, #streets do drawn[k] = streets[k] end
                end
                drawn[i] = hidden
            end
            if cut then hidden.cutEnds = NavCore.cutEnds(street.pts, cut) end
        end
    end
    return {
        streets = drawn, winnerOf = winnerOf, noJunction = noJunction, noJunctionMissing = noJunctionMissing,
        hasKin = hasKin, twinEnds = {}, shut = shut, hide = hide,
        padTol = maxHalf * 2 + ATTACH_SLACK,
        phase = "gate", si = 1, pi = 1,
        gx1 = {}, gy1 = {}, gx2 = {}, gy2 = {}, gsid = {},
        gwidth = {}, gsurface = {}, gmask = {}, gn = 0,
        gminx = {}, gmaxx = {}, gminy = {}, gmaxy = {}, -- 段外框（stepPairs 預篩用）
        buck = {}, bkeys = {}, bn = 0, peakBucket = 0, bucketReferenceCount = 0,
        cuts = {},
        seenPair = {}, pairWork = 0, pairScanWork = 0, cutRecords = 0,
        maxCutsPerSegment = 0, keptEnds = 0, keepKey = {}, kci = 1,
        epMove = {}, epMoveCount = 0, epStreet = {}, junction = {},
        epOrd = {}, epOrdCount = 0, epLink = {}, pinned = {},
        epKeys = {}, rpath = {}, ri = 1, rn = 0, rid = 0,
        bi = 1, ci = 1, pii = nil, pjj = nil,
        tsBuf = {}, graph = nil,
    }
end

-- pinStart：起點是 300 格覆蓋切點且前一子段也已發出＝街道在此連續，不是懸空端點。
-- 回傳是否真的發出（<1mm 的碎段不發，鄰段就不能把共用點當連續切點釘住）。
local function gateEmit(b, x1, y1, x2, y2, sid, width, surface, pinStart)
    if dist2(x1, y1, x2, y2) < 1e-6 then return false end
    local n = b.gn + 1
    if n > MAX_GATE_SEGMENTS then error("gate segment key-space limit exceeded") end
    b.gn = n
    -- 跨街共用端點有合流優先權，避免既有路口被附近單一路段頂點拖走。
    local k1, k2 = quantKey(x1, y1), quantKey(x2, y2)
    if pinStart then b.pinned[k1] = true end
    local cutEnds = b.hide and b.streets[sid].cutEnds
    if cutEnds then
        if cutEnds[k1] then b.pinned[k1] = "cut" end
        if cutEnds[k2] then b.pinned[k2] = "cut" end
    end
    local s1, s2 = b.epStreet[k1], b.epStreet[k2]
    if s1 == nil then b.epStreet[k1] = sid elseif s1 ~= sid then b.junction[k1] = true end
    if s2 == nil then b.epStreet[k2] = sid elseif s2 ~= sid then b.junction[k2] = true end
    -- 既有路段的兩端不得再合流成一點；序號讓無向連邊可用精確整數key。
    local o1 = b.epOrd[k1]
    if not o1 then
        o1 = b.epOrdCount + 1
        b.epOrdCount, b.epOrd[k1] = o1, o1
    end
    local o2 = b.epOrd[k2]
    if not o2 then
        o2 = b.epOrdCount + 1
        b.epOrdCount, b.epOrd[k2] = o2, o2
    end
    if o1 > o2 then o1, o2 = o2, o1 end
    b.epLink[o1 * EP_PAIR_BASE + o2] = true
    b.gx1[n], b.gy1[n], b.gx2[n], b.gy2[n], b.gsid[n] = x1, y1, x2, y2, sid
    b.gwidth[n], b.gsurface[n] = width, surface
    if x1 < x2 then b.gminx[n], b.gmaxx[n] = x1, x2 else b.gminx[n], b.gmaxx[n] = x2, x1 end
    if y1 < y2 then b.gminy[n], b.gmaxy[n] = y1, y2 else b.gminy[n], b.gmaxy[n] = y2, y1 end
    -- 配對 bucket 登記外擴 padTol（最大半寬和＋餘裕）：吸附容差跨桶（主線
    -- y=-1、支路端 y=0 分居 64 格桶界）時不擴張就永遠配不到對（codex 反例）
    local bx1, bx2, by1, by2 = bucketRange(x1, y1, x2, y2, b.padTol)
    for bx = bx1, bx2 do
        for by = by1, by2 do
            local key = bucketKey(bx, by)
            local list = b.buck[key]
            if not list then
                list = {}
                b.buck[key] = list
                b.bn = b.bn + 1
                b.bkeys[b.bn] = key
            end
            b.bucketReferenceCount = b.bucketReferenceCount + 1
            if b.bucketReferenceCount > MAX_BUCKET_REFERENCES then
                error("bucket reference limit exceeded")
            end
            list[#list + 1] = n
            if #list > b.peakBucket then b.peakBucket = #list end
        end
    end
    return true
end

-- 量化點 k 已是官方街道的段端點（官方街道排在自訂道路前面，先由 gateEmit 登記）。
local function officialEnd(b, k)
    local sid = b.epStreet[k]
    return sid ~= nil and not b.streets[sid].custom
end

-- 階段一：依引擎的 300 格街道覆蓋邊界預切，再按子段中點的勝出來源過濾。
-- 沒有覆蓋者、來源未佔該街道格或純資料載體時保留；不可把邊緣的整個
-- 256 格 lotheader 都當成道路覆蓋，否則會裁斷 MOD 道路與原版幹道的接線。
local function stepGate(b, budget)
    local ops = 0
    while ops < budget do
        local street = b.streets[b.si]
        if not street then
            b.phase = "pairs"
            return ops
        end
        local pts = street.pts
        local np = #pts / 2
        if b.pi >= np then
            b.si, b.pi = b.si + 1, 1
        else
            local i = b.pi
            local width = street.segWidth and street.segWidth[i] or street.width
            if not validWidth(width) then width = DEFAULT_HALFW * 2 end
            local surface = street.segSurface and street.segSurface[i] or "unknown"
            if not validSurface(surface) then surface = "unknown" end
            local removed = street.segRemoved and street.segRemoved[i] == true
            local x1, y1 = pts[i * 2 - 1], pts[i * 2]
            local x2, y2 = pts[i * 2 + 1], pts[i * 2 + 2]
            -- 自訂道路（設計稿 1.2）：除了 ends 標 snap 的首尾點，頂點一律釘住——不去吸別人、
            -- 也不被拖走；首尾照原折線位置判斷，300 格預切的子段交界另由 pinStart 釘住。
            -- 落在官方街道端點上的不釘：那一點本來就是路口，照官方規則吸附（官方路網不因此改變）
            local mask = street.custom and street.usableBy or nil
            if mask then
                local k1, k2 = quantKey(x1, y1), quantKey(x2, y2)
                if (i > 1 or street.ends[1] ~= "snap") and not officialEnd(b, k1) then b.pinned[k1] = true end
                if i == np - 1 and street.ends[2] ~= "snap" and not officialEnd(b, k2) then b.pinned[k2] = true end
            end
            if removed then
                ops = ops + 1
            elseif not b.winnerOf then
                if gateEmit(b, x1, y1, x2, y2, b.si, width, surface) and mask then b.gmask[b.gn] = mask end
                ops = ops + 2
            else
                local nts = cellBoundaryTs(x1, y1, x2, y2, b.tsBuf)
                -- 兩側子段都保留的切點只是資料分格，街道在此連續；前一子段被
                -- 裁掉時切點才是真的斷口（MOD 地圖接縫），仍須能吸附。
                local prevKept = false
                for k = 1, nts - 1 do
                    local t0, t1 = b.tsBuf[k], b.tsBuf[k + 1]
                    if t1 - t0 > 1e-9 then
                        local tm = (t0 + t1) * 0.5
                        local mx = x1 + (x2 - x1) * tm
                        local my = y1 + (y2 - y1) * tm
                        local cx, cy = floor(mx / STREET_CELL), floor(my / STREET_CELL)
                        local emitted = false
                        if NavCore.drawsCell(street, b.winnerOf, cx, cy, b.streets) then
                            emitted = gateEmit(b, x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0,
                                x1 + (x2 - x1) * t1, y1 + (y2 - y1) * t1,
                                b.si, width, surface, prevKept)
                            if emitted and mask then b.gmask[b.gn] = mask end
                        end
                        -- 換版本的切點，兩個版本都畫到這裡＝街道在此連續，同 pinStart 釘住；另一邊封掉就是一般的路尾
                        if street.twins and t0 > 1e-9 and emitted ~= prevKept then
                            local node = quantKey(x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0)
                            local key = street.twins[1] .. ":" .. node
                            if b.twinEnds[key] then b.pinned[node] = true end
                            b.twinEnds[key] = true
                        end
                        prevKept = emitted
                        ops = ops + 3
                    end
                end
            end
            b.pi = i + 1
        end
    end
    return ops
end

-- 記切點：t＝沿原始段的排序鍵；(x,y)＝pair-time 世界交點座標。切割一律用
-- 世界座標建節點——兩段共享同一 (x,y) → 同量化節點。絕不可在端點吸附移動
-- 後的幾何上重插 t：同一交點會在兩段算出不同座標（codex 執行反例
-- (50,9.3) vs (50,10)；官方 42.20.3 資料掃描 28/160 交點量化 key 分裂）
local function addCut(b, segIdx, t, x, y)
    b.cutRecords = b.cutRecords + 1
    if b.cutRecords > MAX_CUT_RECORDS then error("cut record limit exceeded") end
    local list = b.cuts[segIdx]
    if not list then
        list = {}
        b.cuts[segIdx] = list
    end
    if #list >= MAX_CUTS_PER_SEGMENT then error("per-segment cut limit exceeded") end
    list[#list + 1] = { t = t, x = x, y = y }
    if #list > b.maxCutsPerSegment then b.maxCutsPerSegment = #list end
end

-- 吸附把路段端點橫向拖走時，原端點照舊留在原線上當切點（t＝0／1），吸附點與它之間
-- 另成一條短接線：直行路徑沿原線走，只有轉進路口那一小段斜接。拖動整段會把長路段
-- 拉斜（AutoDrive 1002x：Station Link Road 南端被併到 4.5 格外的路口點，109 格斜到
-- 路面邊緣；KY-841 南線的頂點被拖到北線，整段畫成跨分隔帶的 V 形）。不計入
-- MAX_CUT_RECORDS（每段至多兩筆、有界），單段切點已滿時保留舊行為。
local function keepEnd(b, segIdx, t, x, y)
    local list = b.cuts[segIdx]
    if not list then
        list = {}
        b.cuts[segIdx] = list
    elseif #list >= MAX_CUTS_PER_SEGMENT then
        return
    end
    list[#list + 1] = { t = t, x = x, y = y }
    b.keptEnds = b.keptEnds + 1
end

-- 段對處理：X 內部交叉互記切點；端點靠近彼段（≤兩路半寬和＋餘裕）者記「端點
-- 吸附」——投影落段內＝T 字（彼段記切點＋端點移往投影點）、投影 clamp 到彼段
-- 端點＝跨街近端點（吸附成同一路口）。吸附是 T 字連通的關鍵：投影切點與支路
-- 端點可差半寬（3-4 格）> 0.5 格量化合併距，只切不移則切了也不連（codex
-- review）；同 d2 競爭取小者，同量化 key 的共享端點一起移動
local function mapTo(b, fx, fy, tx2, ty2, d2)
    local key = quantKey(fx, fy)
    local cur = b.epMove[key]
    if not cur then
        b.epMoveCount = b.epMoveCount + 1
        if b.epMoveCount > MAX_EP_MOVES then error("endpoint move limit exceeded") end
        b.epKeys[b.epMoveCount] = key
    end
    if not cur or d2 < cur.d2 then
        b.epMove[key] = { x = tx2, y = ty2, d2 = d2 }
    end
end

-- (x,y) 是不是就在封掉的路段旁邊（shut＝同一條路裡有封掉路段的版本）。
function NavCore.nearShut(shut, x, y, tol)
    for k = 1, #shut do
        local pts, removed = shut[k].pts, shut[k].segRemoved
        for i = 1, #pts / 2 - 1 do
            if removed[i] == true and projPointSeg(x, y, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2]) <= tol * tol then
                return true
            end
        end
    end
    return false
end

local function tryAttach(b, ex, ey, ax, ay, bx2, by2, cutSeg, tol, shut)
    local pinned = b.pinned
    -- 連續切點不是懸空端點，不得被拖走（AutoDrive 0915 Elder Road：Main St 在
    -- y=11400 的覆蓋切點被拖到 9 格外的 Echo Creek 端點，Elder 西端順著吸附鏈跟過去，
    -- 整段路成了斜穿草地、最遠離路 9.5 格的斜線）。
    if pinned[quantKey(ex, ey)] then return end
    local d2, t, qx, qy = projPointSeg(ex, ey, ax, ay, bx2, by2)
    if d2 > tol * tol or shut and NavCore.nearShut(shut, ex, ey, tol) then return end
    -- 端點 vs 段內判定用世界距離（比例 t 對長段失真，codex review）：投影點落
    -- 彼段端點 1 格內＝端點對端點合流；否則＝真 T 字，切段＋端點吸往投影點
    local da2 = dist2(qx, qy, ax, ay)
    local db2 = dist2(qx, qy, bx2, by2)
    local endTol = ATTACH_END * ATTACH_END
    local px2, py2 = ax, ay
    if db2 < da2 then px2, py2 = bx2, by2 end
    if da2 > endTol and db2 > endTol then px2, py2 = qx, qy end
    if b.hide and NavCore.overHidden(b.hide.rects, ex, ey, px2, py2) then return end
    if da2 <= endTol or db2 <= endTol then
        -- 未宣告端點接入既有路口；同等身分才用小 key 決勝。T字投影仍走下方分支。
        local ka, kb = quantKey(ex, ey), quantKey(px2, py2)
        if ka ~= kb then
            local oa, ob = b.epOrd[ka], b.epOrd[kb]
            if oa > ob then oa, ob = ob, oa end
            if b.epLink[oa * EP_PAIR_BASE + ob] then return end
            if pinned[kb] then
                -- 彼端是連續切點：只能把自己接過去，不能反向拖切點。垂足（段內或延伸線上）距切點
                -- ≤ATTACH_END 就直接接在切點節點上——段內另切會在 stepCut 被 CUT_MERGE 併掉、投影又
                -- 跨 0.5 格量化時支路成孤島（review 反例）；更遠的垂足交給同街鄰段的真 T 字。
                -- 藏路的切口（"cut"）沒有鄰段可接，容差內的路尾都直接接上來。
                local sx, sy = bx2 - ax, by2 - ay
                local l2 = sx * sx + sy * sy
                local along = ((ex - ax) * sx + (ey - ay) * sy) / l2
                if db2 < da2 then along = along - 1 end
                if pinned[kb] == "cut" or along * along * l2 <= endTol then
                    mapTo(b, ex, ey, px2, py2, dist2(ex, ey, px2, py2))
                end
                return
            end
            local ja, jb = b.junction[ka], b.junction[kb]
            if jb and not ja then
                mapTo(b, ex, ey, px2, py2, d2)
            elseif ja and not jb then
                mapTo(b, px2, py2, ex, ey, d2)
            elseif ka < kb then
                mapTo(b, px2, py2, ex, ey, d2)
            else
                mapTo(b, ex, ey, px2, py2, d2)
            end
        end
    else
        addCut(b, cutSeg, t, qx, qy)
        mapTo(b, ex, ey, qx, qy, d2)
    end
end

local function processPair(b, i, j, shut)
    local x1, y1, x2, y2 = b.gx1[i], b.gy1[i], b.gx2[i], b.gy2[i]
    local x3, y3, x4, y4 = b.gx1[j], b.gy1[j], b.gx2[j], b.gy2[j]
    local t, u = segCross(x1, y1, x2, y2, x3, y3, x4, y4)
    if t then
        -- 交點世界座標以 i 段原始幾何算一次、兩段共用同一 (ix,iy)——
        -- 各自插值有浮點差，量化邊界上可能分裂成兩節點
        local ix, iy = x1 + t * (x2 - x1), y1 + t * (y2 - y1)
        -- 自訂道路碰到官方段自己的端點：官方段不在端點上另切（該點本來就是節點；端點被吸走時
        -- 這一刀會在原位多留一個節點），官方路網才和沒有自訂道路時相同。自訂段照切。
        local mi, mj = b.gmask[i], b.gmask[j]
        local k = (mi or mj) and quantKey(ix, iy)
        if not (mj and not mi and (k == quantKey(x1, y1) or k == quantKey(x2, y2))) then
            addCut(b, i, t, ix, iy)
        end
        if not (mi and not mj and (k == quantKey(x3, y3) or k == quantKey(x4, y4))) then
            addCut(b, j, u, ix, iy)
        end
    end
    -- 吸附容差＝兩路半寬和＋路口間隙（street 中心線語義：支路端點停在寬路
    -- 路緣、雙線公路停在近側線）；有一邊是自訂道路時間隙只給 CUSTOM_SLACK
    local slack = (b.gmask[i] or b.gmask[j]) and CUSTOM_SLACK or ATTACH_SLACK
    local tol = b.gwidth[i] * 0.5 + b.gwidth[j] * 0.5 + slack
    tryAttach(b, x1, y1, x3, y3, x4, y4, j, tol, shut)
    tryAttach(b, x2, y2, x3, y3, x4, y4, j, tol, shut)
    tryAttach(b, x3, y3, x1, y1, x2, y2, i, tol, shut)
    tryAttach(b, x4, y4, x1, y1, x2, y2, i, tol, shut)
end

-- 階段 2.5：先把吸附鏈解析到共同代表，再建圖；不能按固定跳數截斷成不同節點。
-- 走鏈、環內選根與路徑壓縮各處理一筆就計一次 budget，長鏈也能跨 tick 續跑。
-- T 字可能形成環，環內取最小 key 的座標；壓縮後 done 節點不再改根。
local function stepResolve(b, budget)
    local ops = 0
    local keys, moves = b.epKeys, b.epMove
    while ops < budget do
        if b.rCycle then
            local i = b.rCycleI
            local pk = b.rpath[i]
            local mv = moves[pk]
            local nk = quantKey(mv.x, mv.y)
            if nk < b.rRootKey then
                b.rRootKey, b.rRootX, b.rRootY = nk, mv.x, mv.y
            end
            if pk == b.rCycle then
                b.rCycle, b.rCycleI = nil, nil
                b.rCompress = b.rn
            else
                b.rCycleI = i - 1
            end
        elseif b.rCompress then
            local i = b.rCompress
            local mv = moves[b.rpath[i]]
            mv.x, mv.y, mv.done = b.rRootX, b.rRootY, true
            b.rpath[i] = nil
            if i == 1 then
                b.rk, b.rn, b.rCompress = nil, 0, nil
                b.rRootKey, b.rRootX, b.rRootY = nil, nil, nil
            else
                b.rCompress = i - 1
            end
        elseif not b.rk then
            local idx = b.ri
            local start = keys[idx]
            if not start then
                b.phase, b.rpath = "cut", nil
                return ops
            end
            b.ri = idx + 1
            local mv = moves[start]
            if not mv.done then
                b.rn, b.rpath[1], b.rid, b.rk = 1, start, idx, start
                mv.walk = idx
            end
        else
            local mv = moves[b.rk]
            local tx, ty = mv.x, mv.y
            local nk = quantKey(tx, ty)
            local nextMove = moves[nk]
            local rootX, rootY
            if not nextMove or (nextMove.x == tx and nextMove.y == ty) then
                rootX, rootY = tx, ty
            elseif nextMove.done then
                rootX, rootY = nextMove.x, nextMove.y
            elseif nextMove.walk == b.rid then
                b.rCycle, b.rCycleI = nk, b.rn
                b.rRootKey, b.rRootX, b.rRootY = nk, tx, ty
            else
                local n = b.rn + 1
                b.rn, b.rpath[n], b.rk = n, nk, nk
                nextMove.walk = b.rid
            end
            if rootX ~= nil then
                b.rRootX, b.rRootY, b.rCompress = rootX, rootY, b.rn
            end
        end
        ops = ops + 1
    end
    return ops
end

-- resolve 期已壓成根座標，cut 期只需單查。
local function resolveMoved(b, x, y)
    local mv = b.epMove[quantKey(x, y)]
    if mv then return mv.x, mv.y end
    return x, y
end

-- 階段二：逐 bucket 桶內配對。budget 是硬上限：桶內 (ii,jj) 游標入 builder
-- state，超額即中斷、下 tick 續跑（codex 反例：100 段同桶時舊版 step(b,1)
-- 一次做完 4950 對——密集第三方地圖單 tick 尖峰）。同對跨桶以 seenPair 去重
-- （段數 ≤MAX_GATE_SEGMENTS，i*(上限+1)+j 數字 key 約 6.9e10，在 2^53 精度內安全）
-- 外框預篩：兩段外框各外擴 processPair 的吸附容差仍不相交＝交叉與吸附都不可能（tryAttach
-- 第一步就是 d2>tol² 返回），跳過且不記 seenPair；剩下的組合照原順序處理，結果逐點不變。
-- 密集的自訂道路（6000 段）同桶上百段，沒有預篩時 130 萬組都要處理、seenPair 也存 130 萬筆
-- （2026-10-23 RoadsPerfE2E 實機建圖一律失敗）。剔除的組合只算 1/8 次操作。
local function stepPairs(b, budget)
    local ops = 0
    local gsid, gw, gm, noJunction = b.gsid, b.gwidth, b.gmask, b.noJunction
    local kinOf = b.hasKin and b.streets or nil
    local minx, maxx, miny, maxy = b.gminx, b.gmaxx, b.gminy, b.gmaxy
    while ops < budget do
        local key = b.bkeys[b.bi]
        if not key then
            b.phase = "resolve"
            return ops
        end
        local list = b.buck[key]
        local n = #list
        local ii = b.pii or 1
        local jj = b.pjj or (ii + 1)
        while ii <= n - 1 do
            local i = list[ii]
            while jj <= n do
                if ops >= budget then
                    b.pii, b.pjj = ii, jj -- 中斷點：下 tick 從同對續跑
                    return ops
                end
                b.pairScanWork = b.pairScanWork + 1
                if b.pairScanWork > MAX_PAIR_SCAN_WORK then
                    error("pair scan work limit exceeded")
                end
                local j = list[jj]
                local cost = 0.125
                local si, sj = gsid[i], gsid[j]
                local nj = noJunction and noJunction[si]
                -- kin 相同＝同一條原版路和地圖帶的副本。逐格拼成一條的（twins）等於同一條街，跳過；
                -- 各畫各的照常相交，只在封掉的路段旁邊不吸附，免得把缺口接回來
                local kin = kinOf and kinOf[si].kin
                if kin and kin ~= kinOf[sj].kin then kin = nil end
                local same = kin and kinOf[si].twins ~= nil
                -- 同街段對跳過（含自交，vanilla 無自交街）；addon noJunction 列的兩街也跳過
                if si ~= sj and not (nj and nj[sj]) and not same then
                    local tol = (gw[i] + gw[j]) * 0.5 + ((gm[i] or gm[j]) and CUSTOM_SLACK or ATTACH_SLACK)
                    if minx[j] - tol <= maxx[i] and minx[i] - tol <= maxx[j]
                        and miny[j] - tol <= maxy[i] and miny[i] - tol <= maxy[j] then
                        cost = 1
                        local a, c = i, j
                        if a > c then a, c = c, a end
                        local pk = a * (MAX_GATE_SEGMENTS + 1) + c
                        if not b.seenPair[pk] then
                            b.pairWork = b.pairWork + 1
                            if b.pairWork > MAX_PAIR_WORK then
                                error("pair work limit exceeded")
                            end
                            b.seenPair[pk] = true
                            processPair(b, a, c, kin and b.shut[kin])
                        end
                    end
                end
                ops = ops + cost
                jj = jj + 1
            end
            ii = ii + 1
            jj = ii + 1
        end
        b.pii, b.pjj = nil, nil
        b.bi = b.bi + 1
        ops = ops + 1
    end
    return ops
end

local function graphNode(g, x, y)
    -- 量化 join：0.5 格內端點視為同一路口（vanilla 端點 join 61 處實證此精度）
    local key = quantKey(x, y)
    local idx = g.nodeByKey[key]
    if idx then return idx end
    idx = g.nodeCount + 1
    if idx > MAX_GRAPH_NODES then error("graph node key-space limit exceeded") end
    g.nodeCount = idx
    g.nodeByKey[key] = idx
    g.nx[idx], g.ny[idx] = x, y
    g.adjHead[idx] = 0
    return idx
end

-- 自訂道路的本機玩家遮罩（Core.roadsActive 的 usableBy：pn0=1、pn1=2、pn2=4、pn3=8 相加）。
-- 邊與 snap 段稀疏存 adjCustom／sCustom：nil＝官方街道，全員可用。Kahlua 沒有位元運算子，一律算術。
local PN_BIT = { [0] = 1, 2, 4, 8 }
local function maskHas(mask, pn)
    if mask == nil then return true end
    local bit = PN_BIT[pn]
    return bit ~= nil and mask % (bit + bit) >= bit
end

local function maskOr(a, b)
    local r, bit = 0, 1
    while bit <= 8 do
        if a % (bit + bit) >= bit or b % (bit + bit) >= bit then r = r + bit end
        bit = bit + bit
    end
    return r
end

-- 重疊邊合併：surface 不同＝unknown、width 取小；遮罩只有兩邊都是自訂才留（聯集），
-- 有一邊是官方＝官方（任何人都能走）。
local function conservativeMetadata(oldSurface, oldWidth, surface, width, oldMask, mask)
    local mergedSurface = oldSurface
    if oldSurface ~= surface then mergedSurface = "unknown" end
    local mergedWidth = oldWidth
    if width < oldWidth then mergedWidth = width end
    local mergedMask = nil
    if oldMask and mask then mergedMask = maskOr(oldMask, mask) end
    return mergedSurface, mergedWidth, mergedMask
end

-- bridge（RoadPatch bridge 路段）只在每個貢獻者都是 bridge 時成立：同一條邊也是官方街＝照官方算。
-- adjBridge／sBridge 稀疏（true 或 nil）。
local function graphEdge(g, a, b, len, surface, width, bridge, mask)
    if a == b then return end
    local lo, hi = a, b
    if lo > hi then lo, hi = hi, lo end
    local ek = lo * (MAX_GRAPH_NODES + 1) + hi -- 節點 ≤MAX_GRAPH_NODES，數字 key 無碰撞
    -- edgeSeen 存正向槽；反向恆為它 +1（下方成對配置），metadata 兩向同步
    local edge = g.edgeSeen[ek]
    if edge then
        local mergedSurface, mergedWidth, mergedMask = conservativeMetadata(
            g.adjSurface[edge], g.adjWidth[edge], surface, width, g.adjCustom[edge], mask)
        g.adjSurface[edge], g.adjSurface[edge + 1] = mergedSurface, mergedSurface
        g.adjWidth[edge], g.adjWidth[edge + 1] = mergedWidth, mergedWidth
        g.adjCustom[edge], g.adjCustom[edge + 1] = mergedMask, mergedMask
        if not bridge then g.adjBridge[edge], g.adjBridge[edge + 1] = nil, nil end
        return
    end
    local e = g.edgeCount + 1
    g.edgeSeen[ek] = e
    g.adjTo[e], g.adjLen[e], g.adjNext[e] = b, len, g.adjHead[a]
    g.adjSurface[e], g.adjWidth[e] = surface, width
    if bridge then g.adjBridge[e], g.adjBridge[e + 1] = true, true end
    if mask then g.adjCustom[e], g.adjCustom[e + 1] = mask, mask end
    g.adjHead[a] = e
    local e2 = e + 1
    g.adjTo[e2], g.adjLen[e2], g.adjNext[e2] = a, len, g.adjHead[b]
    g.adjSurface[e2], g.adjWidth[e2] = surface, width
    g.adjHead[b] = e2
    g.edgeCount = e2
end

-- sName＝該段的街名（navNearestRoad 用）；重疊時官方街名優先。sOwn＝自己的路的 { pn=, id= }
-- （編輯形狀時吸附排除用）；和別條路重疊就清掉，免得排除時連別條路一起跳過。
local function graphSnapSeg(g, x1, y1, x2, y2, a, b2, surface, width, bridge, mask, name, own)
    if a == b2 then return end
    local lo, hi = a, b2
    if lo > hi then lo, hi = hi, lo end
    local ek = lo * (MAX_GRAPH_NODES + 1) + hi
    local seg = g.snapSeen[ek]
    if seg then
        local oldMask = g.sCustom[seg]
        if oldMask and not mask then g.sName[seg] = name end
        if g.sOwn[seg] ~= own then g.sOwn[seg] = nil end
        g.sSurface[seg], g.sWidth[seg], g.sCustom[seg] = conservativeMetadata(
            g.sSurface[seg], g.sWidth[seg], surface, width, oldMask, mask)
        if not bridge then g.sBridge[seg] = nil end
        return
    end
    local s = g.segCount + 1
    g.segCount = s
    g.snapSeen[ek] = s
    g.sx1[s], g.sy1[s], g.sx2[s], g.sy2[s], g.sA[s], g.sB[s] = x1, y1, x2, y2, a, b2
    g.sSurface[s], g.sWidth[s], g.sName[s], g.sOwn[s] = surface, width, name, own
    if bridge then g.sBridge[s] = true end
    if mask then g.sCustom[s] = mask end
    local bx1, bx2, by1, by2 = bucketRange(x1, y1, x2, y2, 0) -- snap 有擴圈查詢，不需 pad
    for bx = bx1, bx2 do
        for by = by1, by2 do
            local key = bucketKey(bx, by)
            local list = g.sbuck[key]
            if not list then
                list = {}
                g.sbuck[key] = list
            end
            list[#list + 1] = s
        end
    end
    bx1, bx2 = floor(bx1 / SNAP_COARSE), floor(bx2 / SNAP_COARSE)
    by1, by2 = floor(by1 / SNAP_COARSE), floor(by2 / SNAP_COARSE)
    if bx1 < g.cbx1 then g.cbx1 = bx1 end
    if bx2 > g.cbx2 then g.cbx2 = bx2 end
    if by1 < g.cby1 then g.cby1 = by1 end
    if by2 > g.cby2 then g.cby2 = by2 end
    for bx = bx1, bx2 do
        for by = by1, by2 do
            local key = bucketKey(bx, by)
            local list = g.cbuck[key]
            if not list then
                list = {}
                g.cbuck[key] = list
            end
            list[#list + 1] = s
        end
    end
end

-- 標記要保留的原端點：端點被吸附橫向拖到路的半寬以上（至少 KEEP_END_LAT）＝拉斜後的線會
-- 壓到路緣或跑出路面。剛好等於半寬也算：vanilla 常把支路端點畫在另一條路的路緣線上，橫拖量
-- 正好是半寬（Rosewood Road 轉角被併到 4 格外的 Angel Road 端點，w8 拖 4.0，整段 202 格斜到
-- 路緣，自駕靠右開進草地）。以點為單位：任一段在該點達到門檻，該點的每一段都保留（同一個原端點／頂點
-- 照舊相連，吸附點只是旁接）；只保留其中一段會在路口畫出往吸附點折去再折回的尖角。
-- 小幅橫移照舊拖動：兩條街各自被併到偏出去的路口點時，各自保留同樣會畫出尖角。
-- 外積²≥門檻²×段長²＝橫移量達到門檻；純沿線延伸的 T 字不算橫移。
-- 自訂道路段經過官方端點時不替那一點做決定：該點保不保留只看官方段，官方路網才和沒有自訂道路時相同。
local function markKeep(b, i)
    local ox1, oy1, ox2, oy2 = b.gx1[i], b.gy1[i], b.gx2[i], b.gy2[i]
    local sx, sy = ox2 - ox1, oy2 - oy1
    local lat = (b.gwidth[i] or 0) * 0.5
    if lat < KEEP_END_LAT then lat = KEEP_END_LAT end
    local lim = lat * lat * (sx * sx + sy * sy)
    local custom = b.gmask[i] ~= nil
    local k1, k2 = quantKey(ox1, oy1), quantKey(ox2, oy2)
    local x, y = resolveMoved(b, ox1, oy1)
    local c = sx * (y - oy1) - sy * (x - ox1)
    if c * c >= lim and not (custom and officialEnd(b, k1)) then b.keepKey[k1] = true end
    x, y = resolveMoved(b, ox2, oy2)
    c = sx * (y - oy2) - sy * (x - ox2)
    if c * c >= lim and not (custom and officialEnd(b, k2)) then b.keepKey[k2] = true end
end

-- 階段三：依切點切割段 → 節點/邊/snap 索引
local function stepCut(b, budget)
    local g = b.graph
    if not g then
        g = {
            nodeCount = 0, edgeCount = 0, segCount = 0, approachRev = b.approachRev, approachId = {},
            nx = {}, ny = {}, nodeByKey = {},
            adjHead = {}, adjNext = {}, adjTo = {}, adjLen = {},
            adjSurface = {}, adjWidth = {}, adjBridge = {}, adjCustom = {}, edgeSeen = {},
            sx1 = {}, sy1 = {}, sx2 = {}, sy2 = {}, sA = {}, sB = {},
            sSurface = {}, sWidth = {}, sBridge = {}, sCustom = {}, sName = {}, sOwn = {},
            sbuck = {}, snapSeen = {},
            cbuck = {}, cbx1 = huge, cbx2 = -huge, cby1 = huge, cby2 = -huge,
        }
        b.graph = g
    end
    local ops = 0
    -- 先逐段標記要保留的原端點（同一點的每一段要一致），標完才切段建圖
    while ops < budget and b.kci <= b.gn do
        markKeep(b, b.kci)
        b.kci = b.kci + 1
        ops = ops + 1
    end
    while ops < budget do
        local i = b.ci
        if i > b.gn then
            b.phase = "chains" -- 自訂道路鏈（NavCore.stepChains）
            -- 建圖完成即釋放中間產物（bucket/切點/去重表佔記憶體大頭）
            b.buck, b.bkeys, b.cuts, b.seenPair = nil, nil, nil, nil
            b.epMove, b.epStreet, b.junction, b.epKeys = nil, nil, nil, nil
            b.epOrd, b.epLink, b.pinned, b.keepKey, b.twinEnds, b.shut = nil, nil, nil, nil, nil, nil
            b.gx1, b.gy1, b.gx2, b.gy2, b.gsid = nil, nil, nil, nil, nil
            b.gwidth, b.gsurface, b.gmask = nil, nil, nil
            return ops
        end
        local ox1, oy1, ox2, oy2 = b.gx1[i], b.gy1[i], b.gx2[i], b.gy2[i]
        local x1, y1 = resolveMoved(b, ox1, oy1)
        local x2, y2 = resolveMoved(b, ox2, oy2)
        local keep, mergeEnd = b.keepKey, CUT_MERGE * CUT_MERGE
        if keep[quantKey(ox1, oy1)] and dist2(x1, y1, ox1, oy1) > mergeEnd then keepEnd(b, i, 0, ox1, oy1) end
        if keep[quantKey(ox2, oy2)] and dist2(x2, y2, ox2, oy2) > mergeEnd then keepEnd(b, i, 1, ox2, oy2) end
        local ts = b.cuts[i]
        local street = b.streets[b.gsid[i]]
        local bridge, mask, name, own = street.bridge == true, b.gmask[i], street.name, street.own
        if not ts then
            local a = graphNode(g, x1, y1)
            local c = graphNode(g, x2, y2)
            local len = sqrt(dist2(x1, y1, x2, y2))
            graphEdge(g, a, c, len, b.gsurface[i], b.gwidth[i], bridge, mask)
            graphSnapSeg(g, x1, y1, x2, y2, a, c, b.gsurface[i], b.gwidth[i], bridge, mask, name, own)
            ops = ops + 3
        else
            -- 依 t 插排（家規禁 table.sort——Kahlua 遞迴 quicksort 已排序輸入
            -- 退化、coroutine 堆疊 3000 上限，verify_mod.py 守衛）
            for si2 = 2, #ts do
                local v = ts[si2]
                local sj = si2 - 1
                while sj >= 1 and ts[sj].t > v.t do
                    ts[sj + 1] = ts[sj]
                    sj = sj - 1
                end
                ts[sj + 1] = v
            end
            -- 節點鏈：moved 起點 → 各切點（pair-time 世界座標）→ moved 終點。
            -- 與前節點距 < CUT_MERGE 的切點跳過（近重合併）；終點節點必建
            -- （端點是 join 身分，其他段共享）——量化撞前節點時 graphEdge 自跳
            local mergeD2 = CUT_MERGE * CUT_MERGE
            local px, py = x1, y1
            local pn = graphNode(g, x1, y1)
            for k = 1, #ts do
                local cut = ts[k]
                if dist2(px, py, cut.x, cut.y) >= mergeD2 then
                    local qn = graphNode(g, cut.x, cut.y)
                    if qn ~= pn then
                        graphEdge(g, pn, qn, sqrt(dist2(px, py, cut.x, cut.y)),
                            b.gsurface[i], b.gwidth[i], bridge, mask)
                        graphSnapSeg(g, px, py, cut.x, cut.y, pn, qn,
                            b.gsurface[i], b.gwidth[i], bridge, mask, name, own)
                        px, py, pn = cut.x, cut.y, qn
                        ops = ops + 3
                    end
                end
            end
            local en = graphNode(g, x2, y2)
            if en ~= pn then
                graphEdge(g, pn, en, sqrt(dist2(px, py, x2, y2)),
                    b.gsurface[i], b.gwidth[i], bridge, mask)
                graphSnapSeg(g, px, py, x2, y2, pn, en,
                    b.gsurface[i], b.gwidth[i], bridge, mask, name, own)
                ops = ops + 3
            end
        end
        b.ci = i + 1
    end
    return ops
end

function NavCore.step(b, budget)
    local spent = 0
    while spent < budget do
        if b.phase == "gate" then
            spent = spent + stepGate(b, budget - spent)
        elseif b.phase == "pairs" then
            spent = spent + stepPairs(b, budget - spent)
        elseif b.phase == "resolve" then
            spent = spent + stepResolve(b, budget - spent)
        elseif b.phase == "cut" then
            spent = spent + stepCut(b, budget - spent)
        elseif b.phase == "chains" then
            spent = spent + NavCore.stepChains(b, budget - spent)
        elseif b.phase == "comp" then
            spent = spent + NavCore.stepComp(b, budget - spent)
        else
            return true
        end
    end
    return b.phase == "done"
end

-- 查詢工作量：堆積推入／彈出、看過的邊、snap 看過的 bucket 與段各算一次。上限＝MAX_QUERY_WORK 與「路網節點＋
-- 邊數」×4 取大（大約是整塊連通分量走完的量）；超過＝這次查詢無路（NavCore.queryRun 收成 noroad），不是引擎故障。
function NavCore.newQuery(g)
    local limit = MAX_QUERY_WORK
    if g and type(g.nodeCount) == "number" and type(g.edgeCount) == "number" then
        local scaled = 4 * (g.nodeCount + g.edgeCount)
        if scaled > limit then limit = scaled end
    end
    return { n = 0, limit = limit }
end
local function queryStep(query, amount)
    query.n = query.n + (amount or 1)
    if query.n > query.limit then error("route query work limit exceeded") end
end

-- snap：擴圈搜 bucket，回最多 maxN 個「不同節點對」候選 {segIdx, d2, t, qx, qy}；
-- pn 用不到的自訂道路段不當候選（pn＝nil 只看官方街道）；skipId＝排除 pn 自己這條路（編輯形狀時）
local function snapCandidates(g, x, y, maxN, query, pn, skipId)
    local found = {}
    local nFound = 0
    for r = 1, #SNAP_RING do
        local radius = SNAP_RING[r]
        local bx1, bx2 = floor((x - radius) / BUCKET), floor((x + radius) / BUCKET)
        local by1, by2 = floor((y - radius) / BUCKET), floor((y + radius) / BUCKET)
        for bx = bx1, bx2 do
            for by = by1, by2 do
                local list = g.sbuck[bucketKey(bx, by)]
                if list then
                    for li = 1, #list do
                        queryStep(query, 1)
                        local s = list[li]
                        local d2, t, qx, qy = projPointSeg(x, y,
                            g.sx1[s], g.sy1[s], g.sx2[s], g.sy2[s])
                        local own = skipId and g.sOwn[s]
                        if d2 <= radius * radius and maskHas(g.sCustom[s], pn)
                            and not (own and own.pn == pn and own.id == skipId)
                        then
                            -- 插入排序保持 d2 升冪、同節點對去重
                            local dup = false
                            for fi = 1, nFound do
                                local f = found[fi]
                                if (g.sA[f.seg] == g.sA[s] and g.sB[f.seg] == g.sB[s]) then
                                    if d2 < f.d2 then
                                        f.seg, f.d2, f.t, f.qx, f.qy = s, d2, t, qx, qy
                                    end
                                    dup = true
                                    break
                                end
                            end
                            if not dup then
                                nFound = nFound + 1
                                found[nFound] = { seg = s, d2 = d2, t = t, qx = qx, qy = qy }
                            end
                        end
                    end
                end
            end
        end
        -- 湊滿 maxN 才止：首圈命中即停會漏掉「最近段是孤島、次近段在外圈」的
        -- 可達候選（終點候選測試抓到——目標距孤島 5 格在首圈、距主網 25 格在
        -- 次圈，A* 對唯一孤島候選必然 nil）。找不到時照舊掃盡全部圈
        if nFound >= maxN then break end
    end
    -- 插入排序（候選小量；家規禁 table.sort，同上）
    for fi2 = 2, nFound do
        local v = found[fi2]
        local fj = fi2 - 1
        while fj >= 1 and found[fj].d2 > v.d2 do
            found[fj + 1] = found[fj]
            fj = fj - 1
        end
        found[fj + 1] = v
    end
    while #found > maxN do found[#found] = nil end
    return found
end

-- snap ring 全空的 fallback：最近投影，回單一候選（同 snapCandidates 候選結構，直接餵 A*）。動機（2026-08-20
-- 實測回報）：軍事基地等深野外目標離路網超過 SNAP_RING 上限 160 格→整條 noroad 連直線都沒有；改為導到路網
-- 最近點，越野末段由繪製端既有 approach 直線蓋住。
-- 從所在粗格（SNAP_COARSE 個 bucket 寬）一圈圈往外掃：掃完第 k 圈，沒看過的段離 (x, y) 超過 k 個粗格寬，
-- 最佳小於它就停；圈蓋住所有登記過的粗格也停。圈只掃登記範圍內的粗格（範圍外沒有段），從第一個碰到
-- 範圍的圈開始。看過的粗格數超過段數（路很少、範圍很大，例如只有兩條相隔 30 萬格的自訂道路）就改逐段
-- 全掃，所以最壞約兩倍段數，不會超過查詢工作量上限。
-- 結果同逐段全掃：同距離取段號小者。只用逐段全掃時 Real USA（96,246 段）每次 0.3 秒以上，深野外帶著
-- 導航目標走路每 3 秒一次；細 bucket 圈在離路 20 公里時要掃十萬個空桶。
local function nearestSnap(g, x, y, query, pn, skipId)
    local bestD2, bqx, bqy, bt, bseg = huge, nil, nil, nil, nil
    local function try(s)
        queryStep(query, 1)
        local d2v, t, qx, qy = projPointSeg(x, y, g.sx1[s], g.sy1[s], g.sx2[s], g.sy2[s])
        if (d2v < bestD2 or (d2v == bestD2 and s < bseg)) and maskHas(g.sCustom[s], pn) then
            local own = skipId and g.sOwn[s]
            if not (own and own.pn == pn and own.id == skipId) then
                bestD2, bqx, bqy, bt, bseg = d2v, qx, qy, t, s
            end
        end
    end
    local x1, x2, y1, y2 = g.cbx1, g.cbx2, g.cby1, g.cby2
    if x1 > x2 then return nil end
    local span = BUCKET * SNAP_COARSE
    local cx, cy, cbuck = floor(x / span), floor(y / span), g.cbuck
    local k, cells = 0, 0
    if x1 - cx > k then k = x1 - cx end
    if cx - x2 > k then k = cx - x2 end
    if y1 - cy > k then k = y1 - cy end
    if cy - y2 > k then k = cy - y2 end
    while true do
        local lo, hi = cx - k, cx + k
        for bx = lo > x1 and lo or x1, hi < x2 and hi or x2 do
            local edge = bx == lo or bx == hi
            local by, top, step = cy - k, cy + k, edge and 1 or 2 * k
            if edge then
                if by < y1 then by = y1 end
                if top > y2 then top = y2 end
            end
            while by <= top do
                if by >= y1 and by <= y2 then
                    queryStep(query, 1)
                    cells = cells + 1
                    local list = cbuck[bucketKey(bx, by)]
                    if list then
                        for li = 1, #list do try(list[li]) end
                    end
                end
                by = by + step
            end
        end
        if bseg and bestD2 < (k * span) * (k * span) then break end
        if lo <= x1 and hi >= x2 and cy - k <= y1 and cy + k >= y2 then break end
        if cells > g.segCount then
            for s = 1, g.segCount do try(s) end
            break
        end
        k = k + 1
    end
    if not bseg then return nil end
    return { seg = bseg, d2 = bestD2, t = bt, qx = bqx, qy = bqy }
end

-- 起或訖的候選裡有自訂道路時，回只看官方街道、最近 2 個不同位置的候選；沒有回 nil。
-- 自訂道路只能多出選項，不能把原本的官方候選擠掉：findRouteInner 用它補比（2026-10-23 E2E）。
-- 同節點對或同投影點的不算：自訂道路接上官方路會把那段切成兩半，兩半都投影到切點，
-- 只取 2 個就會把第二近的官方路擠出去（終點注入節點以 0 長度接到切點，從哪一半進都一樣）
local function officialExtras(g, list, x, y, query)
    local custom = false
    for i = 1, #list do
        if g.sCustom[list[i].seg] ~= nil then custom = true end
    end
    if not custom then return nil end
    local out = nil
    local off = snapCandidates(g, x, y, 6, query, nil, nil)
    if #off == 0 then off[1] = nearestSnap(g, x, y, query, nil, nil) end
    for i = 1, #off do
        local o, dup = off[i], false
        for j = 1, #list do
            local c = list[j]
            if (g.sA[c.seg] == g.sA[o.seg] and g.sB[c.seg] == g.sB[o.seg])
                or dist2(c.qx, c.qy, o.qx, o.qy) < 1e-12 then dup = true end
        end
        for j = 1, out and #out or 0 do
            if dist2(out[j].qx, out[j].qy, o.qx, o.qy) < 1e-12 then dup = true end
        end
        if not dup then
            out = out or {}
            out[#out + 1] = o
            if #out == 2 then break end
        end
    end
    return out
end

local function heapPush(hI, hF, idx, f, query)
    queryStep(query, 1)
    local n = #hI + 1
    hI[n], hF[n] = idx, f
    while n > 1 do
        local p = floor(n / 2)
        if hF[p] <= hF[n] then break end
        hI[p], hI[n], hF[p], hF[n] = hI[n], hI[p], hF[n], hF[p]
        n = p
    end
end

local function heapPop(hI, hF, query)
    queryStep(query, 1)
    local size = #hI
    if size == 0 then return nil end
    local topI = hI[1]
    hI[1], hF[1] = hI[size], hF[size]
    hI[size], hF[size] = nil, nil
    size = size - 1
    local n = 1
    while true do
        local l, r = n * 2, n * 2 + 1
        local m = n
        if l <= size and hF[l] < hF[m] then m = l end
        if r <= size and hF[r] < hF[m] then m = r end
        if m == n then break end
        hI[m], hI[n], hF[m], hF[n] = hI[n], hI[m], hF[n], hF[m]
        n = m
    end
    return topI
end

-- 避讓軟封鎖（nav API v3 detour；v9 起可多圈）：邊對堵點圈的線段距離判定。懲罰不是硬移除
-- ——目標貼著堵點時 A* 仍要給路（吃罰照走），有替代路徑時罰額保證繞開。
local AVOID_PENALTY = 100000 -- 十萬米：任何真實繞路都比它便宜
local function segAvoidHit(x1, y1, x2, y2, ax, ay, ar2)
    local dx, dy = x2 - x1, y2 - y1
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 1e-9 then
        t = ((ax - x1) * dx + (ay - y1) * dy) / len2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local qx, qy = x1 + dx * t, y1 + dy * t
    local ddx, ddy = ax - qx, ay - qy
    return ddx * ddx + ddy * ddy <= ar2
end

-- A* objective 與幾何長分離：adjLen/route.len 永遠是實際世界距離；surface
-- 只進 route.cost。未有實機數據前採保守有界倍率 paved/unknown=1、
-- gravel=1.05、dirt=1.10；width 僅暴露 metadata，MiniMap 不知道消費者車型，
-- 不得代替 AutoDrive 決定窄路代價。bridge（RoadPatch 的 bridge 路段：補官方沒畫的
-- 可通行鋪面帶，不是正式街道）再乘 1.10：差距不到一成時 A* 走官方街（2026-10-20 使用者
-- 裁定，R6 Bone St 停車帶 bridge 只比 Bone St 短 2 m）。倍率皆 >=1，heuristic 仍 admissible。
local function edgeTravelCost(len, surface, _width, bridge)
    local multiplier = 1.0
    if surface == "gravel" then
        multiplier = 1.05
    elseif surface == "dirt" then
        multiplier = 1.10
    end
    if bridge then multiplier = multiplier * 1.10 end
    return len * multiplier
end

-- av＝避讓圈扁平表 { x1, y1, r1², x2, y2, r2², … }（nil＝不避；findRouteInner 組）：任一圈命中＝一份懲罰
local function segmentAvoidPenalty(len, x1, y1, x2, y2, av)
    if len > 1e-6 and av then
        for i = 1, #av, 3 do
            if segAvoidHit(x1, y1, x2, y2, av[i], av[i + 1], av[i + 2]) then return AVOID_PENALTY end
        end
    end
    return 0
end

-- 自訂道路鏈（2026-10-24 使用者同意做）：自訂道路每個頂點都是圖節點，A* 經過時逐點展開，6000 段時長程算路
-- 30–81 ms。中間點＝恰好兩條邊、兩條都是自訂邊而且遮罩相同的節點，其他節點都是路口；A* 從路口沿鏈直接到下一個
-- 路口，不展開中間點。官方邊不壓縮：沒有自訂道路時 A* 與壓縮前逐步相同。鄰接表不動（getNavGraph 照舊是完整圖），
-- 另記 skipTo／skipCost／skipChain[e]（路口走進鏈的邊 e → 另一端路口、整條鏈的 edgeTravelCost 和、鏈號）、
-- chainOf[中間點]＝鏈號、chainEdge[c]＝走鏈的起始邊、chainX1／Y1／X2／Y2[c]＝外框（避讓懲罰預篩）。
-- 只由中間點組成、不接路口的環沒有鏈號，照一般節點展開。
function NavCore.chainInner(g, v)
    local e1 = g.adjHead[v]
    if e1 == 0 then return false end
    local e2 = g.adjNext[e1]
    if e2 == 0 or g.adjNext[e2] ~= 0 then return false end
    local m = g.adjCustom[e1]
    return m ~= nil and m == g.adjCustom[e2]
end

-- 建圖階段四（stepCut 之後）：逐一看節點，路口沿每條通往中間點的邊走到下一個路口，兩頭的入口邊一起記好。
-- 每個看過或走過的節點算一次操作。沒有自訂邊＝不建這些表（Kahlua 沒有 next，用 pairs 試一筆）。
function NavCore.stepChains(b, budget)
    local g = b.graph
    if b.chi == nil then
        local any = false
        for _ in pairs(g.adjCustom) do
            any = true
            break
        end
        if not any then
            b.phase = "comp"
            return 1
        end
        g.skipTo, g.skipCost, g.skipChain, g.chainOf, g.chainEdge = {}, {}, {}, {}, {}
        g.chainX1, g.chainY1, g.chainX2, g.chainY2 = {}, {}, {}, {}
        g.chainCount = 0
        b.chi = 1
    end
    local inner = NavCore.chainInner
    local adjHead, adjNext, adjTo, adjLen = g.adjHead, g.adjNext, g.adjTo, g.adjLen
    local adjSurface, adjWidth, adjBridge = g.adjSurface, g.adjWidth, g.adjBridge
    local nx, ny, skipTo, chainOf = g.nx, g.ny, g.skipTo, g.chainOf
    local ops = 0
    while ops < budget do
        local j = b.chi
        if j > g.nodeCount then
            b.phase = "comp"
            return ops
        end
        ops = ops + 1
        if not inner(g, j) then
            local e = adjHead[j]
            while e ~= 0 do
                if skipTo[e] == nil and inner(g, adjTo[e]) then
                    local c = g.chainCount + 1
                    g.chainCount = c
                    local x1, y1, x2, y2 = nx[j], ny[j], nx[j], ny[j]
                    local cost = edgeTravelCost(adjLen[e], adjSurface[e], adjWidth[e], adjBridge[e])
                    local prev, v, last = j, adjTo[e], e
                    -- 中間點只有兩條邊，往不是來時的那條走；從路口出發一定走到路口（可能是自己）
                    while inner(g, v) do
                        chainOf[v] = c
                        local x, y = nx[v], ny[v]
                        if x < x1 then x1 = x elseif x > x2 then x2 = x end
                        if y < y1 then y1 = y elseif y > y2 then y2 = y end
                        local e1 = adjHead[v]
                        local nxt = adjTo[e1] == prev and adjNext[e1] or e1
                        cost = cost + edgeTravelCost(adjLen[nxt], adjSurface[nxt], adjWidth[nxt], adjBridge[nxt])
                        prev, v, last = v, adjTo[nxt], nxt
                        ops = ops + 1
                    end
                    local x, y = nx[v], ny[v]
                    if x < x1 then x1 = x elseif x > x2 then x2 = x end
                    if y < y1 then y1 = y elseif y > y2 then y2 = y end
                    -- 邊成對配置：奇數號是正向、下一號是反向（graphEdge）
                    local back = last % 2 == 1 and last + 1 or last - 1
                    skipTo[e], g.skipCost[e], g.skipChain[e] = v, cost, c
                    skipTo[back], g.skipCost[back], g.skipChain[back] = j, cost, c
                    g.chainEdge[c] = e
                    g.chainX1[c], g.chainY1[c], g.chainX2[c], g.chainY2[c] = x1, y1, x2, y2
                end
                e = adjNext[e]
            end
        end
        b.chi = j + 1
    end
    return ops
end

-- 建圖最後一段：連通分量編號（g.comp[節點]＝塊號，g.compBig＝節點最多的那塊）。起訖候選不在同一塊時查詢直接
-- 回無路：A* 要把起點那塊整個走完才知道到不了，Real USA 路網斷成 874 塊，這種查詢一次就走 29 萬步。
-- 自訂道路的邊不分遮罩一律算進來，同一塊只表示「也許到得了」，到不到仍由 A* 依玩家遮罩判定。
-- 每個出堆的節點與看過的邊各算一次操作。
function NavCore.stepComp(b, budget)
    local g = b.graph
    local cs = b.comp
    if not cs then
        cs = { stack = {}, v = 1, id = 0, size = 0, bestN = 0 }
        b.comp, g.comp, g.compBig = cs, {}, nil
    end
    local comp, stack, adjHead, adjNext, adjTo = g.comp, cs.stack, g.adjHead, g.adjNext, g.adjTo
    local ops = 0
    while ops < budget do
        local top = #stack
        if top > 0 then
            local v = stack[top]
            stack[top] = nil
            cs.size = cs.size + 1
            local e = adjHead[v]
            while e ~= 0 do
                local w = adjTo[e]
                if not comp[w] then
                    comp[w] = cs.id
                    stack[#stack + 1] = w
                end
                e = adjNext[e]
                ops = ops + 1
            end
        else
            if cs.size > cs.bestN then g.compBig, cs.bestN = cs.id, cs.size end
            local v = cs.v
            if v > g.nodeCount then
                b.phase, b.comp, g.compCount = "done", nil, cs.id
                return ops
            end
            cs.v = v + 1
            if not comp[v] then
                cs.id, cs.size = cs.id + 1, 0
                comp[v] = cs.id
                stack[1] = v
            end
        end
        ops = ops + 1
    end
    return ops
end

-- 大路網的 ALT 地標（Real USA 這類幾萬節點以上的世界）：路網啟用後在背景算，算好才掛上 g.altD（8 張
-- 「地標到每個節點的路網成本」表），之前的查詢只用直線下界（結果相同，只是慢）。地標取最大那塊路網在 8 個
-- 方向（東西南北與四個斜角）最外側的節點，同一個節點只算一次；每個跑一次 Dijkstra（成本＝edgeTravelCost，
-- 自訂道路邊不分遮罩一律算）。看過的節點與邊各算一次操作。回 true＝8 張表都好了（job.D）。
-- Real USA：約 32 MB、Kahlua 約 5.9 秒 CPU（1,836 tick 分幀）；長程算路工作量約剩 1/4、時間約剩 40%。
function NavCore.newAltJob(g)
    return { g = g, phase = "pick", v = 1, score = {}, pick = {}, li = 0, D = {},
        dirs = { 1, 0, -1, 0, 0, 1, 0, -1, 1, 1, 1, -1, -1, 1, -1, -1 }, query = { n = 0, limit = huge } }
end
function NavCore.stepAlt(job, budget)
    local g, ops = job.g, 0
    if job.phase == "pick" then
        local comp, big, nx, ny, dirs, score, pick = g.comp, g.compBig, g.nx, g.ny, job.dirs, job.score, job.pick
        while ops < budget do
            local v = job.v
            if v > g.nodeCount then
                job.phase = "dijkstra"
                break
            end
            job.v = v + 1
            if comp[v] == big then
                local x, y = nx[v], ny[v]
                for i = 1, 8 do
                    local s = x * dirs[i * 2 - 1] + y * dirs[i * 2]
                    if pick[i] == nil or s > score[i] then score[i], pick[i] = s, v end
                end
            end
            ops = ops + 1
        end
        if job.phase == "pick" then return false end
    end
    local adjHead, adjNext, adjTo, adjLen = g.adjHead, g.adjNext, g.adjTo, g.adjLen
    local adjSurface, adjWidth, adjBridge, query = g.adjSurface, g.adjWidth, g.adjBridge, job.query
    while ops < budget do
        local st = job.dj
        if not st then
            local li = job.li + 1
            local src = job.pick[li]
            if li > 8 or src == nil then return true end
            job.li = li
            for j = 1, li - 1 do
                if job.pick[j] == src then job.D[li] = job.D[j] end
            end
            if not job.D[li] then
                st = { D = { [src] = 0 }, done = {}, hI = {}, hF = {} }
                heapPush(st.hI, st.hF, src, 0, query)
                job.dj = st
            end
        else
            local v = heapPop(st.hI, st.hF, query)
            if not v then
                job.D[job.li], job.dj = st.D, nil
            elseif not st.done[v] then
                st.done[v] = true
                local D, f = st.D, st.D[v]
                local e = adjHead[v]
                while e ~= 0 do
                    local w = adjTo[e]
                    local nd = f + edgeTravelCost(adjLen[e], adjSurface[e], adjWidth[e], adjBridge[e])
                    if D[w] == nil or nd < D[w] then
                        D[w] = nd
                        heapPush(st.hI, st.hF, w, nd, query)
                    end
                    e = adjNext[e]
                    ops = ops + 1
                end
            end
        end
        ops = ops + 1
    end
    return false
end

-- 整條跳過的鏈吃到的避讓懲罰＝逐段 segmentAvoidPenalty 的和；外框離每個圈都超過半徑＝0（不可能有段命中）。
-- cache＝這次查詢自己的表（q.chainPen），同一次查詢每條鏈只算一次。
function NavCore.chainPenalty(g, c, av, cache, query)
    local known = cache[c]
    if known then return known end
    local x1, y1, x2, y2 = g.chainX1[c], g.chainY1[c], g.chainX2[c], g.chainY2[c]
    local pen, near = 0, false
    for i = 1, #av, 3 do
        local ax, ay = av[i], av[i + 1]
        local dx = ax < x1 and x1 - ax or (ax > x2 and ax - x2 or 0)
        local dy = ay < y1 and y1 - ay or (ay > y2 and ay - y2 or 0)
        if dx * dx + dy * dy <= av[i + 2] then
            near = true
            break
        end
    end
    if near then
        local nx, ny, adjHead, adjNext, adjTo, adjLen = g.nx, g.ny, g.adjHead, g.adjNext, g.adjTo, g.adjLen
        local chainOf, e = g.chainOf, g.chainEdge[c]
        local prev, v = adjTo[e % 2 == 1 and e + 1 or e - 1], adjTo[e]
        pen = segmentAvoidPenalty(adjLen[e], nx[prev], ny[prev], nx[v], ny[v], av)
        while chainOf[v] == c do
            queryStep(query, 1)
            local e1 = adjHead[v]
            local nxt = adjTo[e1] == prev and adjNext[e1] or e1
            local w = adjTo[nxt]
            pen = pen + segmentAvoidPenalty(adjLen[nxt], nx[v], ny[v], nx[w], ny[w], av)
            prev, v = v, w
        end
    end
    cache[c] = pen
    return pen
end

-- A*（多源多終點，2026-10-23 起）：每個起點候選的投影點→所在段兩端當種子（g＝起點 approach×權重＋段內
-- 成本），每個終點候選是一個臨時節點 Q_k（段兩端→Q_k 另加終點 approach×權重）。一次搜完
-- 所有起訖組合，結果等同逐組跑單源單終點 A* 再比總成本（之前的寫法），工作量約剩一組：補比官方候選
-- （officialExtras）多出的組合不再一組一次 A*（逐組時壓力測試平均工作量 4 倍、最壞 61 ms）。
-- 啟發＝min_k（到 Q_k 的直線＋終點 k 的 approach×權重），Q_k 本身為 0；路網有 ALT 地標時再和地標下界取大
-- （NavCore.altBound）。邊成本不小於長度（倍率 >=1），兩種下界都一致、結果仍最佳。
-- 回 route：len＝路網 pts 的幾何長；cost＝只套 surface 倍率的路網段成本；avoidPenalty 另列。三者皆不污染
-- adjLen，且都不含兩端 approach；sx/sy、ex/ey＝勝出那組起訖候選的投影點。
-- pn：跳過遮罩不含這位本機玩家的自訂道路邊（分割畫面：別人的私路不給走）；起訖候選
-- 已由 snapCandidates 依同一 pn 過濾。route.segCustom[i]＝true 標出走在自訂道路上的段。
-- 自訂道路鏈（NavCore.stepChains）：路口沿 skipTo 一次走完整條鏈；起訖候選所在的鏈這次逐點展開（起點或終點
-- 可能在鏈中間）。路線重建時補回跳過的中間點，每段用自己那條邊的 metadata，輸出和逐點展開時同一種形狀。
-- 工作區（g 值、來源、closed、Q_k 的連結、鏈的開放表與懲罰快取）都在查詢物件 q 裡，路網本身不寫：大路網的
-- 查詢會分幀暫停（NavCore.queryRun），暫停期間別的查詢照常跑。展開段端節點時先放鬆它的 Q_k 連結、由後往前，
-- 再走一般鄰接邊——和舊版「把臨時邊插在鄰接表頭」同一個順序，堆積推入序不變，結果逐點相同。

-- ALT 地標下界：上值放在工廠函式裡（主 chunk 的 local 已近 Kahlua 上限），8 個地標展開寫、不跑迴圈
-- （Kahlua 每次查表都是 HashMap 存取，迴圈版每個節點多 24 次查表，實測慢 15%）。
-- load 在每次推進查詢前換成這個查詢的常數：lo[i]／hi[i]＝地標 i 到各終點段端點的最小／最大成本，off＝段端點
-- 接到 Q_k 的最小成本（含終點 approach）。d(v, Q) ≥ max_i max(lo_i − D_i(v), D_i(v) − hi_i) ＋ off（三角不等式；
-- 路網無向、邊成本對稱）。到不了某個終點段端點的地標 lo＝−∞、hi＝∞，不貢獻；v 不在地標那塊（D_i(v)＝nil）也略過。
-- 地標的成本表含所有自訂道路邊（不分遮罩），遮罩與避讓只會讓實際成本更高，下界仍成立。
NavCore.altLoad, NavCore.altBound = (function()
    local D1, D2, D3, D4, D5, D6, D7, D8
    local a1, a2, a3, a4, a5, a6, a7, a8
    local b1, b2, b3, b4, b5, b6, b7, b8
    local off = 0
    local function load(D, lo, hi, o)
        D1, D2, D3, D4, D5, D6, D7, D8 = D[1], D[2], D[3], D[4], D[5], D[6], D[7], D[8]
        a1, a2, a3, a4, a5, a6, a7, a8 = lo[1], lo[2], lo[3], lo[4], lo[5], lo[6], lo[7], lo[8]
        b1, b2, b3, b4, b5, b6, b7, b8 = hi[1], hi[2], hi[3], hi[4], hi[5], hi[6], hi[7], hi[8]
        off = o
    end
    local function bound(v)
        local best, d, x = 0, nil, nil
        d = D1[v] if d then x = a1 - d if x > best then best = x end x = d - b1 if x > best then best = x end end
        d = D2[v] if d then x = a2 - d if x > best then best = x end x = d - b2 if x > best then best = x end end
        d = D3[v] if d then x = a3 - d if x > best then best = x end x = d - b3 if x > best then best = x end end
        d = D4[v] if d then x = a4 - d if x > best then best = x end x = d - b4 if x > best then best = x end end
        d = D5[v] if d then x = a5 - d if x > best then best = x end x = d - b5 if x > best then best = x end end
        d = D6[v] if d then x = a6 - d if x > best then best = x end x = d - b6 if x > best then best = x end end
        d = D7[v] if d then x = a7 - d if x > best then best = x end x = d - b7 if x > best then best = x end end
        d = D8[v] if d then x = a8 - d if x > best then best = x end x = d - b8 if x > best then best = x end end
        return best + off
    end
    return load, bound
end)()

-- 這次查詢的地標常數（見 altLoad）。路網有 altD（8 張成本表）才呼叫；q.ends／q.ewa 已就緒。
function NavCore.altPrep(g, q)
    local D, ends, ewa = g.altD, q.ends, q.ewa
    local lo, hi, dead, off = {}, {}, {}, huge
    for i = 1, 8 do lo[i], hi[i] = huge, -huge end
    for k = 1, #ends do
        local ec = ends[k]
        for side = 1, 2 do
            local u = side == 1 and g.sA[ec.seg] or g.sB[ec.seg]
            local o = sqrt(dist2(ec.qx, ec.qy, g.nx[u], g.ny[u])) + ewa[k]
            if o < off then off = o end
            for i = 1, 8 do
                local d = D[i][u]
                if d == nil then
                    dead[i] = true
                else
                    if d < lo[i] then lo[i] = d end
                    if d > hi[i] then hi[i] = d end
                end
            end
        end
    end
    for i = 1, 8 do
        if dead[i] then lo[i], hi[i] = -huge, huge end
    end
    q.altLo, q.altHi, q.altOff = lo, hi, off
end

-- 開 A* 工作區並放入種子。回 err（路網或候選資料壞了）或 nil。
function NavCore.astarBegin(g, q)
    if type(g.nx) ~= "table" or type(g.ny) ~= "table" or type(g.adjHead) ~= "table"
        or type(g.adjTo) ~= "table" or type(g.adjLen) ~= "table"
        or type(g.adjNext) ~= "table" or type(g.adjSurface) ~= "table"
        or type(g.adjWidth) ~= "table"
        or type(g.sA) ~= "table" or type(g.sB) ~= "table"
        or type(g.sSurface) ~= "table" or type(g.sWidth) ~= "table"
        or type(g.adjCustom) ~= "table" or type(g.sCustom) ~= "table"
        or type(g.nodeCount) ~= "number"
    then
        return "invalid graph SoA"
    end
    local nx, ny = g.nx, g.ny
    local starts, ends = q.starts, q.ends
    local nStart, nEnd = #starts, #ends
    for k = 1, nStart + nEnd do
        local s = (k <= nStart and starts[k] or ends[k - nStart]).seg
        local a, b = g.sA[s], g.sB[s]
        if not a or not b
            or type(nx[a]) ~= "number" or type(ny[a]) ~= "number"
            or type(nx[b]) ~= "number" or type(ny[b]) ~= "number"
            or not validSurface(g.sSurface[s]) or not validWidth(g.sWidth[s])
        then
            return "invalid snap metadata"
        end
    end
    local w, tx, ty = q.w, q.tx, q.ty
    local eqx, eqy, ewa = {}, {}, {}
    for k = 1, nEnd do
        local ec = ends[k]
        eqx[k], eqy[k], ewa[k] = ec.qx, ec.qy, w * sqrt(dist2(tx, ty, ec.qx, ec.qy)) + (ec.miss or 0)
    end
    q.eqx, q.eqy, q.ewa = eqx, eqy, ewa
    -- 同一次查詢只決定一次：守車道會找好幾輪，地標剛好在兩輪之間掛上會讓分幀和同步挑到不同的等價路線
    if q.useAlt == nil then q.useAlt = g.altD ~= nil end
    local useAlt = q.useAlt
    if useAlt then
        NavCore.altPrep(g, q)
        NavCore.altLoad(g.altD, q.altLo, q.altHi, q.altOff)
    end
    local altBound = NavCore.altBound
    local function heur(x, y, v)
        local hv = huge
        for k = 1, nEnd do
            local d = sqrt(dist2(x, y, eqx[k], eqy[k])) + ewa[k]
            if d < hv then hv = d end
        end
        if useAlt then
            local lb = altBound(v)
            if lb > hv then hv = lb end
        end
        return hv
    end
    local endLink = {}
    for k = 1, nEnd do
        local s = ends[k].seg
        for side = 1, 2 do
            local node = side == 1 and g.sA[s] or g.sB[s]
            local list = endLink[node]
            if not list then
                list = {}
                endLink[node] = list
            end
            list[#list + 1] = k
        end
    end
    local open = {}
    if g.chainOf then
        for k = 1, nStart + nEnd do
            local s = (k <= nStart and starts[k] or ends[k - nStart]).seg
            local c = g.chainOf[g.sA[s]] or g.chainOf[g.sB[s]]
            if c then open[c] = true end
        end
    end
    local gS, fromN, fromEdge, closed, seedOf, hI, hF = {}, {}, {}, {}, {}, {}, {}
    q.heur, q.endLink, q.chainOpen, q.chainPen = heur, endLink, open, {}
    q.gS, q.fromN, q.fromEdge, q.closed, q.seedOf, q.hI, q.hF = gS, fromN, fromEdge, closed, seedOf, hI, hF
    q.nodeCount, q.bit = g.nodeCount, PN_BIT[q.pn]
    local query, av, sx, sy = q.query, q.av, q.sx, q.sy
    for k = 1, nStart do
        local sc = starts[k]
        local s = sc.seg
        local wa = w * sqrt(dist2(sx, sy, sc.qx, sc.qy))
        for side = 1, 2 do
            local node = side == 1 and g.sA[s] or g.sB[s]
            local len = sqrt(dist2(sc.qx, sc.qy, nx[node], ny[node]))
            local gv = wa + edgeTravelCost(len, g.sSurface[s], g.sWidth[s], g.sBridge[s])
                + segmentAvoidPenalty(len, sc.qx, sc.qy, nx[node], ny[node], av)
            if gS[node] == nil or gv < gS[node] then
                gS[node], fromN[node], fromEdge[node], closed[node] = gv, 0, 0, false
                seedOf[node] = k
                heapPush(hI, hF, node, gv + heur(nx[node], ny[node], node), query)
            end
        end
    end
    return nil
end

-- 推進 A* 至多約 budget 次工作量（以出堆前的累計判斷，最後一個節點的邊會跑完）。回 true＝結束：
-- q.reached＝勝出的 Q_k；沒有它＝堆空了、到不了。
function NavCore.astarStep(q, budget)
    local g, query = q.g, q.query
    if q.altLo then NavCore.altLoad(g.altD, q.altLo, q.altHi, q.altOff) end
    local stop = query.n + budget
    local nx, ny, nodeCount = g.nx, g.ny, q.nodeCount
    local adjHead, adjTo, adjLen, adjNext = g.adjHead, g.adjTo, g.adjLen, g.adjNext
    local adjSurface, adjWidth, adjBridge, adjCustom = g.adjSurface, g.adjWidth, g.adjBridge, g.adjCustom
    local sSurface, sWidth, sBridge, sCustom = g.sSurface, g.sWidth, g.sBridge, g.sCustom
    local skipTo, skipCost, skipChain = g.skipTo or {}, g.skipCost, g.skipChain
    local gS, fromN, fromEdge, closed = q.gS, q.fromN, q.fromEdge, q.closed
    local hI, hF, endLink, ends, ewa = q.hI, q.hF, q.endLink, q.ends, q.ewa
    local chainOpen, chainPen, av, bit, heur = q.chainOpen, q.chainPen, q.av, q.bit, q.heur
    while query.n < stop do
        local n = heapPop(hI, hF, query)
        if not n then return true end
        if not closed[n] then
            if n > nodeCount then
                q.reached = n
                return true
            end
            closed[n] = true
            local gn = gS[n]
            local links = endLink[n]
            if links then
                for i = #links, 1, -1 do
                    queryStep(query, 1)
                    local k = links[i]
                    local ec = ends[k]
                    local s = ec.seg
                    local m = sCustom[s]
                    if m == nil or (bit and m % (bit + bit) >= bit) then
                        local to = nodeCount + k
                        local edgeLen = sqrt(dist2(ec.qx, ec.qy, nx[n], ny[n]))
                        local ng = gn + edgeTravelCost(edgeLen, sSurface[s], sWidth[s], sBridge[s])
                            + segmentAvoidPenalty(edgeLen, nx[n], ny[n], ec.qx, ec.qy, av) + ewa[k]
                        if gS[to] == nil or ng < gS[to] then
                            gS[to], fromN[to], fromEdge[to], closed[to] = ng, n, 0, false
                            heapPush(hI, hF, to, ng, query)
                        end
                    end
                end
            end
            local e = adjHead[n]
            while e ~= 0 do
                queryStep(query, 1)
                local m = adjCustom[e]
                if m == nil or (bit and m % (bit + bit) >= bit) then
                    local to, ng = skipTo[e], nil
                    if to and not chainOpen[skipChain[e]] then
                        ng = gn + skipCost[e]
                        if av then ng = ng + NavCore.chainPenalty(g, skipChain[e], av, chainPen, query) end
                    else
                        to = adjTo[e]
                        local edgeLen = adjLen[e]
                        ng = gn + edgeTravelCost(edgeLen, adjSurface[e], adjWidth[e], adjBridge[e])
                            + segmentAvoidPenalty(edgeLen, nx[n], ny[n], nx[to], ny[to], av)
                    end
                    if gS[to] == nil or ng < gS[to] then
                        gS[to], fromN[to], fromEdge[to], closed[to] = ng, n, e, false
                        heapPush(hI, hF, to, ng + heur(nx[to], ny[to], to), query)
                    end
                end
                e = adjNext[e]
            end
        end
    end
    return false
end

-- 從 q.reached 回溯出 route table（節點鏈反向；fromEdge 保存每一段的 surface/width 身分）。
function NavCore.astarRoute(q)
    local g, reached, nodeCount = q.g, q.reached, q.nodeCount
    local fromN, fromEdge, starts, av = q.fromN, q.fromEdge, q.starts, q.av
    local nx, ny, adjHead, adjTo, adjNext = g.nx, g.ny, g.adjHead, g.adjTo, g.adjNext
    local adjSurface, adjWidth, adjBridge, adjCustom = g.adjSurface, g.adjWidth, g.adjBridge, g.adjCustom
    local skipTo = g.skipTo or {}
    local ec = q.ends[reached - nodeCount]
    local chain = {}
    local cn = 0
    local n = reached
    while n ~= 0 do
        cn = cn + 1
        chain[cn] = n
        n = fromN[n]
    end
    local sc = starts[q.seedOf[chain[cn]]]
    local pts, segSurface, segWidth, segCustom = {}, {}, {}, {}
    local np, routeLen, routeCost, avoidPenalty = 2, 0, 0, 0
    pts[1], pts[2] = sc.qx, sc.qy -- 起錨（玩家 snap 投影點）
    -- 接一點：與前一點重合（起錨=首節點）時跳過，metadata 也不可多一格。
    local function emit(x, y, surface, width, bridge, mask)
        local prevX, prevY = pts[np - 1], pts[np]
        local edgeLen = sqrt(dist2(prevX, prevY, x, y))
        if edgeLen > 1e-6 then
            np = np + 2
            pts[np - 1], pts[np] = x, y
            local segmentIndex = np / 2 - 1
            segSurface[segmentIndex], segWidth[segmentIndex] = surface, width
            if mask then segCustom[segmentIndex] = true end
            routeLen = routeLen + edgeLen
            routeCost = routeCost + edgeTravelCost(edgeLen, surface, width, bridge)
            avoidPenalty = avoidPenalty
                + segmentAvoidPenalty(edgeLen, prevX, prevY, x, y, av)
        end
    end
    for i = cn, 1, -1 do
        local node = chain[i]
        if fromN[node] == 0 then          -- 起點種子：走的是勝出起點候選的 snap 段
            local s = sc.seg
            emit(nx[node], ny[node], g.sSurface[s], g.sWidth[s], g.sBridge[s], g.sCustom[s])
        elseif node == reached then       -- Q_k 不在路網裡，用勝出終點候選的 snap 段
            local s = ec.seg
            emit(ec.qx, ec.qy, g.sSurface[s], g.sWidth[s], g.sBridge[s], g.sCustom[s])
        else
            local edge = fromEdge[node]
            if skipTo[edge] == node then  -- 整條跳過的鏈：補回中間點（中間點只有兩條邊）
                local prev, v = fromN[node], adjTo[edge]
                while v ~= node do
                    emit(nx[v], ny[v], adjSurface[edge], adjWidth[edge], adjBridge[edge], adjCustom[edge])
                    local e1 = adjHead[v]
                    edge = adjTo[e1] == prev and adjNext[e1] or e1
                    prev, v = v, adjTo[edge]
                end
            end
            emit(nx[node], ny[node], adjSurface[edge], adjWidth[edge], adjBridge[edge], adjCustom[edge])
        end
    end
    return {
        pts = pts, len = routeLen, cost = routeCost, avoidPenalty = avoidPenalty,
        segSurface = segSurface, segWidth = segWidth, segCustom = segCustom, approachSurface = "unknown",
        sx = sc.qx, sy = sc.qy, ex = ec.qx, ey = ec.qy,
        tx = q.tx, ty = q.ty,
    }
end

-- 同段直達和 A* 要用同一筆終點代價；不寫進路段 cost、len 或避讓懲罰。
function NavCore.considerRoute(q, r, ec)
    local cost = r.cost + r.avoidPenalty + (ec.miss or 0)
        + q.w * (sqrt(dist2(q.sx, q.sy, r.sx, r.sy)) + sqrt(dist2(q.tx, q.ty, r.ex, r.ey)))
    if not q.best or cost < q.best._cost then
        r._cost = cost
        q.best = r
    end
end

-- 垂足在段內才用路幅；死路盡頭外不能把半寬當成可往前開的距離。
function NavCore.onRoad(g, c)
    local width = g.sWidth[c.seg]
    -- 世界座標相減有捨入誤差，沿斜向正好一格時距離平方可能略大於 1。
    local d2 = c.d2 - 1e-9
    return d2 <= width * width * 0.25 and (d2 <= 1 or (c.t > 0 and c.t < 1))
end

function NavCore.vehicleSnaps(g, starts, ends, w)
    local origin
    for i = 1, #starts do
        if NavCore.onRoad(g, starts[i]) then origin = starts[i].seg; break end
    end
    if not origin then return end
    local comp = g.comp and g.comp[g.sA[origin]]
    local driveway = false
    for i = 1, #ends do
        local c = ends[i]
        if g.sCustom[c.seg] and NavCore.onRoad(g, c) and comp and g.comp[g.sA[c.seg]] == comp then
            driveway = true
            break
        end
    end
    -- 不從路外的自訂段起步；找車道入口時也不借旁邊的平行路抄近路。
    for i = #starts, 1, -1 do
        local c = starts[i]
        if (driveway or g.sCustom[c.seg]) and not NavCore.onRoad(g, c) then table.remove(starts, i) end
    end
    if not driveway then return end
    -- 只對附近卻停不到站的候選補到 20 格越野成本（自駕接線上限），不強制長繞或穿避讓圈。
    for i = 1, #ends do
        local c = ends[i]
        local reach = math.max(5, g.sWidth[c.seg] * 0.5 + 1)
        if c.d2 > reach * reach and c.d2 < 400 and g.comp[g.sA[c.seg]] == comp then
            c.miss = w * (20 - sqrt(c.d2))
        end
    end
end

-- 開車時守住車道（2026-12-24 作者裁定，issue #2）：分隔道路的來回車道只隔約 10 格，越野接到對面（×12 也才約
-- 130）比繞到開口便宜，路線會停在對向。起或訖有一個候選在路面上、另一個不在，就只留路面上的那個。
-- 回剪過的 (starts, ends)；不必剪回 nil。候選有自訂道路時不管，照 officialExtras／vehicleSnaps 的規則。
function NavCore.keepSide(g, starts, ends)
    local function pick(list)
        local a, b = list[1], list[2]
        if not b then return nil end
        local on = NavCore.onRoad(g, a)
        if on == NavCore.onRoad(g, b) then return nil end
        return { on and a or b }
    end
    for i = 1, #starts do if g.sCustom[starts[i].seg] then return nil end end
    for i = 1, #ends do if g.sCustom[ends[i].seg] then return nil end end
    local s, e = pick(starts), pick(ends)
    if not s and not e then return nil end
    return s or starts, e or ends
end

-- 守車道的查詢找完一輪後，決定要不要換候選再找（q.side 由 queryBegin 設）；回 true＝已換好，繼續跑 A*。
-- 每一輪各有完整的工作量上限（上限本來就照一輪走完整塊路網算）：共用一份的話，前一輪用掉太多會讓原本有路的變成無路。
-- 合用＝每一端都接在 20 格內（自駕接線上限，超過就拒絕起步）或不比不守車道時遠，且沒有因此變成長度 0（自駕開不了）。
-- 第一輪：剪過的候選，兩端都在 20 格內又有長度就收工。
-- 第二輪：原本的候選，得到不守車道的路線來比。第一輪走不通（不同塊，或只靠別的玩家的自訂道路相連——g.comp
--   不分玩家）就用它；第一輪合用就用第一輪。
-- 第三輪：守住車道，路外那端只留最近、又不會落在守住的那個點的候選；不合用就用第二輪的。
function NavCore.nextSide(q)
    local side, best = q.side, q.best
    if q.err or not side then return false end
    local starts, ends = side.starts, side.ends
    local function fits(r, old)
        local s, e = 400, 400
        if old then
            s = math.max(s, dist2(q.sx, q.sy, old.sx, old.sy))
            e = math.max(e, dist2(q.tx, q.ty, old.ex, old.ey))
        end
        return (r.len > 0.01 or old and old.len <= 0.01) and dist2(q.sx, q.sy, r.sx, r.sy) <= s
            and dist2(q.tx, q.ty, r.ex, r.ey) <= e
    end
    local function lone(list, kept)
        local a, b, c = list[1], list[2], kept[1]
        return { b and dist2(a.qx, a.qy, c.qx, c.qy) < 1e-4 and b or a }
    end
    if side.old then
        q.best = best and fits(best, side.old) and best or side.old
        return false
    elseif not side.wide then
        if best and fits(best, nil) then return false end
        side.kept, side.wide = best, true
        starts, ends = side.allStarts, side.allEnds
    else
        if not side.kept or fits(side.kept, best) then
            q.best = side.kept or best
            return false
        end
        side.old = best
        starts, ends = lone(starts, ends), lone(ends, starts)
    end
    q.best, q.reached = nil, nil
    q.query.limit = q.query.n + NavCore.newQuery(q.g).limit
    NavCore.beginSnaps(q, starts, ends)
    return true
end

-- 對外：找路。起、終點各取 2 候選（不同節點對）——起點防「玩家在兩路之間先走
-- 反方向」，終點防「最近段是斷連孤島、次近段可達卻回 nil」（codex review）。
-- 總代價含兩端 approach 距離（×approachWeight，缺省 3＝徒步；車上由呼叫端給 12），
-- 所有起訖組合一起比（同段直達＋一次多源多終點 A*），取最便宜。
-- extraAvoid（v9，可省）＝更多避讓圈的扁平表 { x1, y1, r1, … }（同一次查詢的懲罰與主圈相同；requestDetour 已驗參）。
-- maxSnap（v10，可省）＝起點候選的投影距離上限：超過的候選不參賽——改道時跳出避讓圈、從百米外的路起步
-- 會比繞合法迴圈便宜（AutoDrive 拖車調頭 why=far）。最近的候選也超過時不剪，與不傳相同（消費者看 snapDist 拒收）。
-- pn（可省）＝本機玩家槽：只用它能走的自訂道路；nil＝只走官方街道。
-- 候選裡有自訂道路時，另補最近 2 個官方候選再比（officialExtras），自訂道路只多出選項、不擠掉官方候選。
-- 查詢分兩段：NavCore.routeQuery 算候選、同段直達與 A* 種子；NavCore.queryRun 推進 A*（可分幀）。
function NavCore.queryBegin(q, g, sx, sy, tx, ty, avoidX, avoidY, avoidR, approachWeight, extraAvoid, maxSnap, pn)
    q.g, q.sx, q.sy, q.tx, q.ty, q.w, q.pn = g, sx, sy, tx, ty, approachWeight or 3, pn
    q.phase = "done"
    if not g or g.nodeCount == 0 then return end
    local av = nil
    if type(avoidR) == "number" and avoidR > 0
        and type(avoidX) == "number" and type(avoidY) == "number" then
        av = { avoidX, avoidY, avoidR * avoidR }
    end
    if type(extraAvoid) == "table" then
        for i = 1, #extraAvoid - 2, 3 do
            local ex, ey, er = extraAvoid[i], extraAvoid[i + 1], extraAvoid[i + 2]
            if type(ex) == "number" and type(ey) == "number" and type(er) == "number" and er > 0 then
                if not av then av = {} end
                local k = #av
                av[k + 1], av[k + 2], av[k + 3] = ex, ey, er * er
            end
        end
    end
    q.av = av
    local query = NavCore.newQuery(g)
    q.query = query
    local starts = snapCandidates(g, sx, sy, 2, query, pn, nil)
    if #starts == 0 then starts[1] = nearestSnap(g, sx, sy, query, pn, nil) end
    if not starts[1] then return end
    if maxSnap and starts[1].d2 <= maxSnap * maxSnap then
        -- starts 依 d2 升冪：從尾端剪掉超過上限的
        while starts[#starts].d2 > maxSnap * maxSnap do starts[#starts] = nil end
    end
    local ends = snapCandidates(g, tx, ty, 2, query, pn, nil)
    if #ends == 0 then ends[1] = nearestSnap(g, tx, ty, query, pn, nil) end
    if not ends[1] then return end
    if q.w == 12 and not av then
        local ks, ke = NavCore.keepSide(g, starts, ends)
        if ks then
            q.side = { starts = ks, ends = ke, allStarts = starts, allEnds = ends }
            return NavCore.beginSnaps(q, ks, ke)
        end
    end
    -- 補官方候選（2026-10-23 E2E：目標旁的自訂死路佔走 2 個終點候選，徒步只能沿它繞 506 格；存路前停在
    -- 官方路上越野 63 格）
    local xs = officialExtras(g, starts, sx, sy, query)
    for i = 1, xs and #xs or 0 do
        if not maxSnap or xs[i].d2 <= maxSnap * maxSnap then starts[#starts + 1] = xs[i] end
    end
    local xe = officialExtras(g, ends, tx, ty, query)
    for i = 1, xe and #xe or 0 do ends[#ends + 1] = xe[i] end
    if pn ~= nil and q.w == 12 then NavCore.vehicleSnaps(g, starts, ends, q.w) end
    NavCore.beginSnaps(q, starts, ends)
end

-- 用選定的起訖候選開始找路：同段直達當場比，其餘放 A* 種子。
function NavCore.beginSnaps(q, starts, ends)
    local g, tx, ty, av = q.g, q.tx, q.ty, q.av
    q.phase = "done"
    q.starts, q.ends = starts, ends
    -- 起終 snap 同一路段：段內直達（A* 圖上無段中點間的邊，會繞經段端折返成 U 形——測試「gate 勝者段」
    -- 抓到的路徑膨脹）。直達吃到避讓懲罰時，繞行由下面的 A* 比出來（同段的兩端也是種子與終點）
    for i = 1, #starts do
        for ei = 1, #ends do
            local sc, ec = starts[i], ends[ei]
            if sc.seg == ec.seg then
                local dlen = sqrt(dist2(sc.qx, sc.qy, ec.qx, ec.qy))
                local surface, width = g.sSurface[sc.seg], g.sWidth[sc.seg]
                NavCore.considerRoute(q, {
                    pts = { sc.qx, sc.qy, ec.qx, ec.qy },
                    len = dlen, cost = edgeTravelCost(dlen, surface, width, g.sBridge[sc.seg]),
                    avoidPenalty = segmentAvoidPenalty(dlen, sc.qx, sc.qy, ec.qx, ec.qy, av),
                    segSurface = { surface }, segWidth = { width },
                    segCustom = { g.sCustom[sc.seg] ~= nil or nil },
                    approachSurface = "unknown",
                    sx = sc.qx, sy = sc.qy, ex = ec.qx, ey = ec.qy,
                    tx = tx, ty = ty,
                }, ec)
            end
        end
    end
    -- 起訖候選沒有一組在同一塊路網（NavCore.stepComp）：A* 只會把起點那塊走完，直接收工
    local comp = g.comp
    if comp then
        local reach, shared = {}, false
        for i = 1, #starts do reach[comp[g.sA[starts[i].seg]]] = true end
        for i = 1, #ends do
            if reach[comp[g.sA[ends[i].seg]]] then
                shared = true
                break
            end
        end
        if not shared then return end
    end
    local err = NavCore.astarBegin(g, q)
    if err then
        q.err = err
        return
    end
    q.phase = "astar"
end

-- 結束查詢並放掉工作區（暫停中的大查詢一份就有幾萬筆）。
function NavCore.queryClose(q)
    q.done, q.phase = true, "done"
    q.gS, q.fromN, q.fromEdge, q.closed, q.seedOf, q.hI, q.hF = nil, nil, nil, nil, nil, nil, nil
    q.heur, q.endLink, q.chainOpen, q.chainPen = nil, nil, nil, nil
end

function NavCore.queryAdvance(q, budget)
    local stop = q.query and q.query.n + budget
    repeat
        if q.phase == "astar" then
            if not NavCore.astarStep(q, stop - q.query.n) then return end
            if q.reached then NavCore.considerRoute(q, NavCore.astarRoute(q), q.ends[q.reached - q.nodeCount]) end
        end
    until not NavCore.nextSide(q)
    -- snapDist（nav API v4 additive）＝查詢起點到路線首點（起點 snap 投影點）的
    -- 直線距離，即消費者必須越野走完的接線長度；路線品質的單一數字判準。
    -- 純新增欄位，不改任何既有欄位語意（len/cost 照舊不含兩端 approach）
    local best = not q.err and q.best or nil
    if best then best.snapDist = sqrt(dist2(q.sx, q.sy, best.sx, best.sy)) end
    q.route = best
    NavCore.queryClose(q)
end

-- 拋錯收尾：工作量超過上限＝這次查詢無路（q.exhausted），其他例外記在 q.err（呼叫端 log 後同樣當無路）。
function NavCore.queryFail(q, err)
    if tostring(err):find("route query work limit exceeded", 1, true) then
        q.exhausted = true
    else
        q.err = err
    end
    q.route = nil
    NavCore.queryClose(q)
end

-- 開一次查詢（參數同 findRoute）。回 q；不必跑 A*（snap 不到、起訖不在同一塊路網）時當場收尾：
-- q.done＝true，結果已在 q.route／q.err。
function NavCore.routeQuery(g, sx, sy, tx, ty, avoidX, avoidY, avoidR, approachWeight, extraAvoid, maxSnap, pn)
    local q = { done = false }
    local ok, err = pcall(NavCore.queryBegin, q, g, sx, sy, tx, ty, avoidX, avoidY, avoidR, approachWeight,
        extraAvoid, maxSnap, pn)
    if not ok then
        NavCore.queryFail(q, err)
    elseif q.phase ~= "astar" then
        NavCore.queryRun(q, 0)
    end
    return q
end

-- 推進查詢至多約 budget 次工作量（huge＝一次算完）。回 true＝結束：q.route（nil＝無路）、q.err＝內部例外
-- （呼叫端 log 後當無路）、q.exhausted＝工作量超過上限（當無路）。
function NavCore.queryRun(q, budget)
    if q.done then return true end
    local ok, err = pcall(NavCore.queryAdvance, q, budget)
    if not ok then NavCore.queryFail(q, err) end
    return q.done
end

-- 同步找路：回 (route, err)；route＝nil 且 err＝nil＝無路（含工作量超過上限）。
function NavCore.findRoute(g, sx, sy, tx, ty, avoidX, avoidY, avoidR, approachWeight, extraAvoid, maxSnap, pn)
    local q = NavCore.routeQuery(g, sx, sy, tx, ty, avoidX, avoidY, avoidR, approachWeight, extraAvoid, maxSnap, pn)
    NavCore.queryRun(q, huge)
    return q.route, q.err
end

-- 車身掃過的膠囊與路幅相交：中間交叉，或任一端點到另一段的距離在兩半寬和以內。
function NavCore.touchesApproach(ex, ey, tx, ty, ax, ay, bx, by, radius)
    if math.max(ax, bx) < math.min(ex, tx) - radius or math.min(ax, bx) > math.max(ex, tx) + radius
        or math.max(ay, by) < math.min(ey, ty) - radius or math.min(ay, by) > math.max(ey, ty) + radius
    then return false end
    local r2 = radius * radius
    return projPointSeg(ex, ey, ax, ay, bx, by) <= r2 or projPointSeg(tx, ty, ax, ay, bx, by) <= r2
        or projPointSeg(ax, ay, ex, ey, tx, ty) <= r2 or projPointSeg(bx, by, ex, ey, tx, ty) <= r2
        or segCross(ex, ey, tx, ty, ax, ay, bx, by) ~= nil
end

-- 形狀點或圖格邊界可把同一路切成多段。沿終段方向串起節點，斷口、平行路與分岔都不能豁免。
function NavCore.oneStraightRoad(g, hits, count, origin)
    if count == 1 then return true end
    local x, y = g.sx1[origin], g.sy1[origin]
    local dx, dy = g.sx2[origin] - x, g.sy2[origin] - y
    local links, first, lo = {}, nil, huge
    for s in pairs(hits) do
        if g.sName[s] ~= g.sName[origin] or g.sWidth[s] ~= g.sWidth[origin]
            or g.sSurface[s] ~= g.sSurface[origin] then return false end
        local ax, ay, bx, by = g.sx1[s] - x, g.sy1[s] - y, g.sx2[s] - x, g.sy2[s] - y
        if math.abs(dx * ay - dy * ax) > 1e-6 or math.abs(dx * by - dy * bx) > 1e-6 then return false end
        local a, b, u, v = g.sA[s], g.sB[s], dx * ax + dy * ay, dx * bx + dy * by
        if u > v then a, b, u = b, a, v end
        if links[a] then return false end
        links[a] = b
        if u < lo then first, lo = a, u end
    end
    for i = 1, count do
        first = links[first]
        if not first then return false end
    end
    return true
end

-- 車道上重算可能只剩自訂段。只走本機玩家有權使用的邊找官方入口，不能用不分玩家的 comp。
function NavCore.hasStreetExit(g, node, pn)
    local queue, seen = { node }, { [node] = true }
    local i = 1
    while queue[i] do
        local edge = g.adjHead[queue[i]]
        while edge ~= 0 do
            local nextNode, mask = g.adjTo[edge], g.adjCustom[edge]
            if not mask and not g.adjBridge[edge] then return true end
            if mask and maskHas(mask, pn) and not seen[nextNode] then
                queue[#queue + 1], seen[nextNode] = nextNode, true
            end
            edge = g.adjNext[edge]
        end
        i = i + 1
    end
    return false
end

-- 只豁免實際駛來的末段，且目標投影必須留在終錨。
function NavCore.clearApproach(g, route, visible, pad, pn)
    local pts, n = route.pts, #route.pts
    if n < 4 then return false end
    local ex, ey, tx, ty = route.ex, route.ey, route.tx, route.ty
    local px, py = pts[n - 3], pts[n - 2]
    local last = n / 2 - 1
    local custom = route.segCustom[last] == true
    local bx1, bx2, by1, by2 = bucketRange(ex, ey, tx, ty, pad + MAX_WIDTH * 0.5)
    local hits, count, origin = {}, 0, nil
    local remaining = dist2(ex, ey, tx, ty)
    for bx = bx1, bx2 do
        for by = by1, by2 do
            local list = g.sbuck[bucketKey(bx, by)]
            for i = 1, list and #list or 0 do
                local s = list[i]
                local ax, ay, dx, dy = g.sx1[s], g.sy1[s], g.sx2[s], g.sy2[s]
                if not hits[s] and NavCore.touchesApproach(ex, ey, tx, ty, ax, ay, dx, dy, pad + g.sWidth[s] * 0.5) then
                    local mask = g.sCustom[s]
                    if g.sBridge[s] or (mask ~= nil) ~= custom or not maskHas(mask, pn) then return false end
                    local d2, _, qx, qy = projPointSeg(tx, ty, ax, ay, dx, dy)
                    -- 成本較低的終錨可能落在垂足前一個形狀點；同一直路上只容許起點圓頭內的偏移。
                    local offset = dist2(qx, qy, ex, ey)
                    if d2 + 1e-8 < remaining and (custom or offset > pad * pad) then return false end
                    hits[s], count = true, count + 1
                    if offset <= 1e-8 and projPointSeg(px, py, ax, ay, dx, dy) <= 0.25 then
                        origin = s
                    end
                end
            end
        end
    end
    if not origin or not NavCore.oneStraightRoad(g, hits, count, origin) then return false end
    if custom then
        local i = last - 1
        while i > 0 and route.segCustom[i] do i = i - 1 end
        if i == 0 and not NavCore.hasStreetExit(g, g.sA[origin], pn) then return false end
    end
    -- 原始線另查：停用、超額、斷開都不能視為空地；只認真正畫到終錨的非 free 末端。
    local ownEnd = false
    for i = 1, #visible do
        local entry = visible[i]
        local road = entry.road
        local p = road.pts
        for k = 1, #p - 2, 2 do
            local ax, ay, bx, by = p[k], p[k + 1], p[k + 2], p[k + 3]
            if NavCore.touchesApproach(ex, ey, tx, ty, ax, ay, bx, by, pad + road.segWidth[(k + 1) / 2] * 0.5) then
                -- 入口會被建圖吸到中線；來向已由圖驗證，不再拿吸附後的點去對原稿。
                if not custom or not entry.enabled or road.overBudget or (ownEnd and ownEnd ~= road) then return false end
                if not ownEnd then
                    if road.ends[1] ~= "snap" or road.ends[2] ~= "snap" then return false end
                    if dist2(p[1], p[2], ex, ey) >= 1e-8 and dist2(p[#p - 1], p[#p], ex, ey) >= 1e-8 then return false end
                    ownEnd = road
                end
            end
        end
    end
    return not custom or ownEnd ~= false
end

-- 路網上離 (x, y) 最近、pn 用得到的一點（畫線吸附、存檔「接上」、找不到道路時的起點）。
-- 超過 maxDist 回 nil；name＝該段街名（自訂道路是道路名），custom＝該段只屬自訂道路。
-- skipRoadId（可省）：跳過 pn 自己那條 id 的路（編輯形狀時端點不吸回舊版本）；別人的同名 id 不受影響。
function NavCore.nearestRoad(g, pn, x, y, maxDist, skipRoadId)
    if not g or g.segCount == 0 then return nil end
    local query = NavCore.newQuery(g)
    local c = snapCandidates(g, x, y, 1, query, pn, skipRoadId)[1]
    if not c and maxDist > SNAP_RING[#SNAP_RING] then c = nearestSnap(g, x, y, query, pn, skipRoadId) end
    if not c or c.d2 > maxDist * maxDist then return nil end
    return { x = c.qx, y = c.qy, dist = sqrt(c.d2), name = g.sName[c.seg] or "",
        custom = g.sCustom[c.seg] ~= nil, onRoad = not g.sBridge[c.seg] and c.d2 <= 8 * 8 and NavCore.onRoad(g, c) }
end

-- Core.roadsActive 的 { road=, usableBy= } 轉成建圖街道，接在 out 後面（out 是官方街道的副本）。
-- 形狀同 RoadPatch add：searchable=false、沒有來源目錄（cell gate 一律保留）；另帶 custom／
-- ends（只有 "free" 不接，其餘當 "snap"）／usableBy。點列複製一份：建圖期間改路不影響這份快照。
-- 壞資料整條略過。回 (加入條數, 略過條數)。
function NavCore.customStreets(entries, out)
    local n, added, skipped = #out, 0, 0
    for i = 1, #entries do
        local entry = entries[i]
        local road = type(entry) == "table" and entry.road or nil
        local mask = type(entry) == "table" and entry.usableBy or nil
        local street = nil
        if type(road) == "table" and type(mask) == "number" and mask >= 1 and mask <= 15 and mask % 1 == 0
            and validStreetPoints(road.pts) and type(road.segWidth) == "table"
            and type(road.segSurface) == "table"
        then
            local src, ends = road.pts, type(road.ends) == "table" and road.ends or {}
            local pts = {}
            for k = 1, #src do pts[k] = src[k] end
            street = {
                name = type(road.name) == "string" and road.name or "", pts = pts, width = 0,
                searchable = false, custom = true, usableBy = mask,
                own = entry.ownerPn ~= nil and entry.roadId ~= nil
                    and { pn = entry.ownerPn, id = entry.roadId } or nil,
                ends = { ends[1] == "free" and "free" or "snap", ends[2] == "free" and "free" or "snap" },
                segRemoved = {}, segWidth = {}, segSurface = {},
            }
            for k = 1, #src / 2 - 1 do
                local w, s = road.segWidth[k], road.segSurface[k]
                if not validWidth(w) then
                    street = nil
                    break
                end
                street.segRemoved[k], street.segWidth[k] = false, w
                street.segSurface[k] = validSurface(s) and s or "unknown"
                if w > street.width then street.width = w end
            end
        end
        if street then
            n, added = n + 1, added + 1
            out[n] = street
        else
            skipped = skipped + 1
        end
    end
    return added, skipped
end

-- 偏航增量投影：從 fromIdx（點序，1-based）±窗口找玩家到路線的最近投影。
-- 回 (距離, 最佳點序, 投影點 x, y)——窗口外的更近段刻意不找：語意是「離開
-- 目前走廊」。投影點供繪製端做行進裁切（route 從玩家目前進度畫起，approach
-- 連到投影點——不裁切會畫一條從玩家拉回出發錨的回頭直線，codex/claude review）
-- window＝nil 用 PROGRESS_WINDOW；背景算完剛換上的路線傳 huge 整條找一次（算的期間玩家可能已走過前面幾十段）。
function NavCore.distToRoute(route, x, y, fromIdx, window)
    local pts = route.pts
    local np = #pts / 2
    if np < 2 then return huge, 1, pts[1] or 0, pts[2] or 0 end
    window = window or PROGRESS_WINDOW
    local i1 = fromIdx - window
    if i1 < 1 then i1 = 1 end
    local i2 = fromIdx + window
    if i2 > np - 1 then i2 = np - 1 end
    local bestD2, bestI, bestX, bestY = huge, fromIdx, pts[1], pts[2]
    for i = i1, i2 do
        local d2, _, qx, qy = projPointSeg(x, y,
            pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
        if d2 < bestD2 then bestD2, bestI, bestX, bestY = d2, i, qx, qy end
    end
    -- 分隔道路要繞過開口再折回來，寬路上靠著分隔帶時對向那段可能比較近。要跳到不相鄰、人又不在它路面上的段之前，
    -- 先看目前這段（含前後一段）：還在路面上就留著，不然還沒走的迴轉會被當成走過。垂足要在段內、在路線起點，
    -- 或落在兩段相接的轉角；直直開過段尾不算。
    local widths = route.segWidth
    local half = widths[bestI] * 0.5
    if (bestI < fromIdx - 1 or bestI > fromIdx + 1) and bestD2 > half * half then
        local near, last = huge, nil
        for i = math.max(i1, fromIdx - 1), math.min(i2, fromIdx + 1) do
            local d2, t, qx, qy = projPointSeg(x, y,
                pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2])
            half = widths[i] * 0.5
            if d2 < near and d2 <= half * half + 1e-9 and t < 1 and (t > 0 or i == 1 or last == 1) then
                near, bestD2, bestI, bestX, bestY = d2, d2, i, qx, qy
            end
            last = t
        end
    end
    return sqrt(bestD2), bestI, bestX, bestY
end

-- Railroad 剔除謂詞：英文子串「Railroad」／「Branch Line」（42.21 原版
-- WorldMapStreet.RAILROAD_STRINGS 同一組；vanilla 命名「... Railroad (A - B)」與 Railway
-- St 等真街名可區分）∪ vanilla 10 條鐵路的首點幾何簽名——舊式 XML 漢化把
-- streets.xml 原名直接換成譯名時（raw untranslated 本身就是中文，無英文原名可取；codex/grok
-- review）幾何簽名仍命中；且不可改比中文詞：中文資料另有「鐵路街」類真街道
-- 會被誤殺（codex review）。簽名生成自 42.20.3 vanilla streets.xml（round(x*2)
-- ":"round(y*2) 首點量化；再生方法見 scripts/test_nav_route.lua 對應測試）。
-- Old Muldraugh Station Branch Line：2026-09-29 E2E branchline-sp 沿線五處 125/125 取樣皆為
-- industry_railroad 鐵軌 tile（同南方鐵路對照組），42.21 起納入。
-- 已知限制：地圖 MOD 自帶鐵路且非英文 Railroad／Branch Line 命名者漏剔（原設計即如此）
local RAILROAD_SIGS = {
    ["25396:5323"] = true,   -- Louisville Railroad (Valley Station - Louisville)（42.22.2 及以前叫 Doe Valley - Louisville）
    ["25329:8953"] = true,   -- Northern Railroad (Muldraugh - Valley Station)（42.22.2 及以前叫 Muldraugh - Doe Valley）
    ["23472:20392"] = true,  -- Southern Railroad (Muldraugh - Fort Knox)
    ["22371:27600"] = true,  -- Southern Railroad (Muldraugh - Fort Knox) 南段
    ["20284:28261"] = true,  -- Southwestern Railroad (Fort Knox - Irvington)
    ["1641:23707"] = true,   -- Western Railroad (Ekron - Brandenburg)
    ["5223:28161"] = true,   -- Western Railroad (Irvington - Ekron)
    ["4061:13391"] = true,   -- Indiana Railroad (Brandenburg - Indiana)
    ["4476:13391"] = true,   -- Northwestern Railroad (Muldraugh - Brandenburg)
    ["23798:21280"] = true,  -- Old Muldraugh Station Branch Line
}
function NavCore.isRailroadStreet(name, x0, y0)
    if type(name) == "string" and (name:find("Railroad", 1, true) or name:find("Branch Line", 1, true)) then
        return true
    end
    if type(x0) == "number" and type(y0) == "number" then
        local sig = floor(x0 * 2 + 0.5) .. ":" .. floor(y0 * 2 + 0.5)
        if RAILROAD_SIGS[sig] then return true end
    end
    return false
end

NavCore.projPointSeg = projPointSeg       -- 測試面
NavCore.segCross = segCross
NavCore.cellBoundaryTs = cellBoundaryTs
NavCore.snapCandidates = snapCandidates
NavCore.geometryKey = geometryKey
NavCore.fingerprintKey = fingerprintKey
NavCore.segmentId = segmentId
NavCore.edgeTravelCost = edgeTravelCost
NavCore.graphNode = graphNode
NavCore.addCut = addCut
NavCore.mapTo = mapTo
NavCore.stepResolve = stepResolve
NavCore.gateEmit = gateEmit
NavCore.queryStep = queryStep
-- test:navroute-core:end

Core.validStreetPoints = validStreetPoints
Core.validStreetWidth = validWidth

--------------------------------------------------------------------------------
-- 遊戲整合：抽取器 / winnerOf / OnTick 編譯泵 / ensureRoute / 繪製
--------------------------------------------------------------------------------
local logOnce = {}
local function logf(key, msg)
    if logOnce[key] then return end
    logOnce[key] = true
    print("[MinidoracatMiniMap] NavRoute: " .. msg)
end

-- 引擎狀態機：idle → extracting → building → ready | failed（failed＝本場次
-- 不再重試，直線行為照舊）。idle＋engine.nodata＝上次探測到的容器是空的、
-- per-inner 每秒重試中（見 kickEngine）——idle 不再保證「首個繪製幀必推進」。
-- OnGameStart 重置：客戶端 Lua 進存檔不重載（本 repo 以 OnCreatePlayer/InitPlayer
-- 處理 per-world 狀態的既有慣例即為此），換檔不重置會把上一世界的 graph／failed
-- 帶進新世界（codex/grok review）
-- 自訂道路欄位（見 newGraphBuilder 一節）：customRev＝道路版本（換世界不歸零）、attemptRev＝最近一次
-- 含自訂道路建圖的版本、pending＝背景重建中的 builder、baseStreets／baseWof／baseSegments＝官方街道、
-- baseEmpty＝讀不到官方街道時只用自訂道路建的圖、nodataRev、rebuildAt、probeTick。
local engine = {
    state = "idle", extract = nil, builder = nil, graph = nil,
    patchState = "raw",
    searchState = "ok",
    customRev = 0,
}
local navRoutes = {} -- [pn] = { state="ok|noroad", route=, tx=, ty=, progressIdx=,
                     --          progX=, progY=, lastBuildMs=, buildX=, buildY=,
                     --          failX=, failY= }
                     -- buildX/buildY＝上次 A* 的起點；偏航重算的位移閘門用
                     -- stale＝大路網換了新圖、下一次查詢照新圖重算（算完前照回這條）；
                     -- relocate＝背景剛算完換上、下一次查詢整條找目前進度
-- 行程全程預覽的獨立快取（v6）：宣告在這裡＝與 navRoutes 同受 OnGameStart 世界
-- 重置管轄，但兩張表永不互相讀寫（活動段 identity／進度只屬 navRoutes）。
-- [pn] = { state=, revision=, graph=, weight=, segs=, total=, done=, dist= }
local navPreview = {}
-- v11 待接受的改道（requestDetour 第 9 參 deferCommit）：[key] = { entry＝要寫進 navRoutes 的快取條目, base＝算的當下
-- navRoutes[key] }。宣告在這裡＝讓快取失效的兩處（世界重置、clearRoute）一併撤銷：base 是 nil 時
-- 「清快取」前後都是 nil，commitDetour 只比 base 分不出來，舊候選會被寫進失效後的快取。
-- v14 同一格也放大路網分幀中的改道（allowPending）：{ q＝NavCore.routeQuery 的查詢, 起點與權重, 呼叫參數 }，
-- 沒有 entry；queryTick 推進，消費者同參數再呼叫時交付（detourCore）。換圖與上面兩處一起清。
local navDetours = {}
-- 大路網分幀算的路線查詢（ensureRoute 開、queryTick 推進）：[key] = { q＝NavCore.routeQuery 的查詢, tx=, ty=,
-- weight=, px=, py=（起點）, base＝開查詢當下的 navRoutes[key] }。key 同 navRoutes。算完時快取已被換掉
-- （改道覆寫、清快取）就丟掉結果。與 navRoutes 同受世界重置、clearRoute、換圖管轄。
local navQueries = {}

-- 街道覆蓋查詢：dir 優先序取自主檔 getLoadedMapDirs（index 1＝最高）。
-- 鏡像 MapFiles.postLoad/hasCell300（42.20.4 MapFiles.java:120-134）：
-- 街道格原點換算成 256 格 lot，原點與對角 (+1,+1) 兩個 lot 都存在才算覆蓋。
-- WorldMapStreets.initObscuredCells（:155-175）只裁來源自身也佔用的街道格；
-- 來源邊緣未佔用或未知來源維持 fail-open；已認證載體由呼叫端傳 canonicalSrc。
-- 全域 map priority 缺失/拋錯/形狀錯誤仍不可建 ready graph。
-- test:nav-winner:start
local function makeWinnerOf()
    if type(Core.getLoadedMapDirs) ~= "function" then
        return nil, "getLoadedMapDirs missing"
    end
    local ok, dirsMap = pcall(Core.getLoadedMapDirs)
    if not ok then return nil, "getLoadedMapDirs failed: " .. tostring(dirsMap) end
    if type(dirsMap) ~= "table" then return nil, "map priority is not a table" end
    local ordered, seenIndex = {}, {}
    local maxIdx, count = 0, 0
    for dir, idx in pairs(dirsMap) do
        if type(dir) ~= "string" or dir == "" or type(idx) ~= "number"
            or idx < 1 or idx > 1024 or idx % 1 ~= 0 or seenIndex[idx]
        then
            return nil, "map priority shape invalid"
        end
        seenIndex[idx], ordered[idx] = true, dir
        if idx > maxIdx then maxIdx = idx end
        count = count + 1
    end
    if count == 0 then return nil, "map priority empty" end
    local cacheWin, cacheDir = {}, {}
    local function hasStreetCell(dir, cx, cy, key)
        local dk = dir .. ":" .. key
        local has = cacheDir[dk]
        if has == nil then
            local lx = floor(cx * STREET_CELL / LOT_CELL)
            local ly = floor(cy * STREET_CELL / LOT_CELL)
            has = fileExists("media/maps/" .. dir .. "/" .. lx .. "_" .. ly .. ".lotheader")
                and fileExists("media/maps/" .. dir .. "/" .. (lx + 1) .. "_" .. (ly + 1) .. ".lotheader")
            cacheDir[dk] = has
        end
        return has
    end
    return function(cx, cy, src)
        local key = cx * 100000 + cy
        if src and not hasStreetCell(src, cx, cy, key) then return nil end
        local winner = cacheWin[key]
        if winner ~= nil then return winner or nil end
        for i = 1, maxIdx do
            local dir = ordered[i]
            if dir and hasStreetCell(dir, cx, cy, key) then
                cacheWin[key] = dir
                return dir
            end
        end
        cacheWin[key] = false
        return nil
    end
end
Core.makeStreetWinner = makeWinnerOf
-- test:nav-winner:end

-- 先按地圖目錄、再按 byIndex 讀取來源，保留原先去重與每 tick 計數。
-- 每個實體容器只認證一次；來源的完整幾何集合不能由不同容器拼湊。
-- src 保留資源來源，認證成功才另記 canonicalSrc，讓載體路網也受官方實體格覆蓋。
-- 不對玩家地圖 add/clearStreetData；載入由 ensureStreetData 與原版 loader 負責。
-- test:nav-extract:start（scripts/test_nav_kick.lua 抽本區段；依賴 getStreets/getLotDirectories/logf/MAX_STREET_CONTAINERS 由 prelude 注入）
local function beginExtract(mapAPI)
    local streetsAPI = mapAPI:getStreetsAPI()
    if not streetsAPI then return nil end
    if type(getStreets) ~= "function" then
        logf("api", "getStreets global missing (needs PZ 42.20+)")
        return nil
    end
    local total = streetsAPI:getStreetDataCount()
    if total == 0 then
        -- 「這個實例現在沒街道」≠「這個世界沒街道」：小地圖與世界地圖是兩個
        -- 獨立 WorldMap 容器（兩側皆由主檔 ensureStreetData 補載：小地圖 InitPlayer
        -- 、世界地圖每次 ShowWorldMap），任一側空都不得讓引擎進 failed 終態——
        -- 2026-09-05 MP 回報：空側先冷啟動（設目標當幀哪一側先繪製不可控）＝
        -- 該世界導航永久退直線，即使另一側容器是滿的。回 retry 讓另一側／
        -- 稍後重試（節流在 kickEngine）
        logf("nodata", "no street data on this map instance; will retry")
        return nil, true
    end
    if total > MAX_STREET_CONTAINERS then error("street container limit exceeded") end
    local patch = MinidoracatMiniMapRoadPatches
    if type(patch) ~= "table" or patch.schemaVersion ~= 1 or type(patch.tag) ~= "string"
        or type(patch.targetSrc) ~= "string" or patch.targetSrc == ""
        or type(patch.geometrySet) ~= "table" or type(patch.geometryCount) ~= "number"
        or patch.geometryCount < 1 or patch.geometryCount % 1 ~= 0
    then
        patch = nil
    end
    if patch then
        local count = 0
        for fingerprint, compact in pairs(patch.geometrySet) do
            if type(fingerprint) ~= "string" or type(compact) ~= "string" or compact == "" then
                patch = nil
                break
            end
            count = count + 1
        end
        if patch and count ~= patch.geometryCount then patch = nil end
    end
    local officialDir
    local targetLow = patch and patch.targetSrc:lower()
    local list = {}
    local seenRel, seenData = {}, {}
    local dirs = getLotDirectories()
    for i = 1, dirs:size() do
        local dir = dirs:get(i - 1)
        if targetLow and dir:lower() == targetLow and not officialDir then officialDir = dir end
        local rel = "media/maps/" .. dir .. "/streets.xml"
        local relKey = rel:lower()
        if not seenRel[relKey] then
            seenRel[relKey] = true
            local data = streetsAPI:getStreetDataByRelativeFileName(rel)
            if data then
                if #list >= MAX_STREET_CONTAINERS then error("street container limit exceeded") end
                list[#list + 1] = { data = data, src = dir, repeated = seenData[data] }
                seenData[data] = true
            end
        end
        -- addon 補充道路（作者沒放進 streets.xml 的路）：歸屬該地圖目錄，吃同一套 cell winner；
        -- 不套該目錄的 streetRepairs（修正索引對的是作者 XML，不是補充檔）。
        local supplement = Core and Core.streetSupplement and Core.streetSupplement(dir)
        if supplement then
            local supKey = supplement.file:lower()
            if not seenRel[supKey] then
                seenRel[supKey] = true
                local data = streetsAPI:getStreetDataByRelativeFileName(supplement.file)
                if data then
                    if #list >= MAX_STREET_CONTAINERS then error("street container limit exceeded") end
                    list[#list + 1] = { data = data, src = dir, repeated = seenData[data], supplement = true }
                    seenData[data] = true
                end
            end
        end
    end
    local knownN = #list
    for i = 0, total - 1 do
        if #list >= MAX_STREET_CONTAINERS then error("street container limit exceeded") end
        local data = streetsAPI:getStreetDataByIndex(i)
        list[#list + 1] = { data = data, src = nil, repeated = seenData[data] }
        if data then seenData[data] = true end
    end
    if #list > knownN + knownN then
        logf("unknown", string.format(
            "street containers: %d known by dir, %d total (by-index fallback)",
            knownN, total))
    end
    return {
        list = list, li = 1, si = 0, seenSig = {}, out = {}, outN = 0,
        rawPts = {}, groups = {}, groupOf = {}, gi = 1, twins = {}, hasKin = false,
        copies = {}, whole = {}, officials = {}, oi = 1,
        processedStreetCount = 0, totalSegments = 0, searchNameChars = 0,
        omittedSearchNames = 0,
        patch = patch, officialDir = officialDir, tsBuf = {}, pointReads = 0, dropped = 0,
    }
end
-- test:nav-extract:end

-- 抽取分幀：每 tick 有限跨界呼叫（getUntranslatedText/getNumPoints/getPointX/Y
-- 全是 Java bridge；同步全抽 ~15k 次 ≈ 數十 ms > 16.7ms 幀預算，會在設目標
-- 當幀掉幀——codex review）。回 true＝抽取完成
local EXTRACT_STREETS_PER_TICK = 48
local function sourceOwnsRoadCells(ex, source, pts)
    for i = 1, #pts - 2, 2 do
        local x1, y1, x2, y2 = pts[i], pts[i + 1], pts[i + 2], pts[i + 3]
        local n = cellBoundaryTs(x1, y1, x2, y2, ex.tsBuf)
        for j = 1, n - 1 do
            local t = (ex.tsBuf[j] + ex.tsBuf[j + 1]) * 0.5
            -- 端點剛好在格界上會切出零長度的一段（或原始點重複），那不算進到隔壁格
            if ex.tsBuf[j + 1] - ex.tsBuf[j] > 1e-9 and (x1 ~= x2 or y1 ~= y2) and ex.wof(floor((x1 + (x2 - x1) * t) / STREET_CELL),
                floor((y1 + (y2 - y1) * t) / STREET_CELL), source) ~= nil then
                return true
            end
        end
    end
    return false
end

-- 翻譯載體常整包帶著「上一版」官方 streets.xml（統一漢化 v3.35＝42.20.4）：TIS 重畫過的街
-- 指紋對不上現行 geometrySet，整包認證失敗、RoadPatch 全數不套。generator 以釘選的舊版官方
-- audit 產生 patch.legacy（舊指紋 → 現行點列＋路寬）。換算結果是否真是現行官方街道由呼叫端
-- 的 geometrySet 檢查把關；壞條目換算不出現行指紋，該街照舊判不符（fail closed）。
local function legacyUpgrade(ex, fingerprint)
    local legacy = type(ex.patch.legacy) == "table" and ex.patch.legacy[fingerprint]
    if type(legacy) ~= "table" then return nil end
    return fingerprintOf(legacy.pts, legacy.width), legacy
end

-- 與 stepExtract 的 rawSig／sig 同算法（點數用 #pts / 2 直接串接）：Kahlua 把整數值 double
-- 印成 "4"（KahluaUtil.numberToString），標準 Lua 5.4 印成 "4.0"；兩邊各自一致即可比對。
local function sigOf(pts)
    local n = #pts
    return n / 2 .. ":" .. floor(pts[1] * 2 + 0.5) .. ":" .. floor(pts[2] * 2 + 0.5)
        .. ":" .. floor(pts[n - 1] * 2 + 0.5) .. ":" .. floor(pts[n] * 2 + 0.5)
end

-- 收進抽取結果：上限檢查、超量街名改成不可搜尋。
function NavCore.pushStreet(ex, street)
    local segments = #street.pts / 2 - 1
    if ex.totalSegments + segments > MAX_RAW_SEGMENTS then error("raw segment limit exceeded") end
    if ex.outN - ex.dropped >= MAX_STREETS then error("street count limit exceeded") end
    local name, originalName = street.name, street.originalName
    local nameChars = #name + (originalName and #originalName or 0)
    if #name > MAX_STREET_NAME_LENGTH
        or (originalName and #originalName > MAX_STREET_NAME_LENGTH)
        or ex.searchNameChars + nameChars > MAX_SEARCH_NAME_CHARS then
        street.name, street.originalName, street.searchable = "", nil, false
        ex.omittedSearchNames = ex.omittedSearchNames + 1
    else
        ex.searchNameChars = ex.searchNameChars + nameChars
    end
    ex.totalSegments = ex.totalSegments + segments
    ex.outN = ex.outN + 1
    ex.out[ex.outN] = street
    street.pushed = true
end

-- 標記丟棄並退回占用的額度；真正移除在抽取結束時壓縮。
function NavCore.dropStreet(ex, street)
    if not street.pushed then return end -- 還沒收下，沒占額度
    street.dropped = true
    ex.dropped = ex.dropped + 1
    ex.totalSegments = ex.totalSegments - (#street.pts / 2 - 1)
    if street.searchable then
        ex.searchNameChars = ex.searchNameChars - #street.name - (street.originalName and #street.originalName or 0)
    else
        ex.omittedSearchNames = ex.omittedSearchNames - 1
    end
end

-- 地圖 MOD 帶了一條和原版同簽名的路（補充道路照抄原版點列、作者把原版 streets.xml 抄進自己的地圖）：
-- 原版那條一定留下，否則指紋不齊、RoadPatch 整包不套；MOD 那條只在它自己佔用的格子算數（那裡的地是它的，
-- 其他地方的地是原版的）。撞到的先分組，全部容器讀完、知道誰是原版之後才結算，結果與載入順序無關；
-- 兩條都留的配成 twins，交給 NavCore.drawsCell 逐格決定畫誰。沒有原版（含認證過的載體）就照舊先到先贏。
function NavCore.isOfficialRow(ex, street)
    return ex.officialDir ~= nil and (street.canonicalSrc or street.src) == ex.officialDir
end

-- 撞到已收下的 holder 還要不要讀：原版（或認證中的載體）撞到非原版的、另一張地圖的副本。其餘照舊丟棄。
function NavCore.contends(ex, entry, holder)
    if not ex.officialDir or entry.repeated then return false end
    if entry.official or entry.cert then return not NavCore.isOfficialRow(ex, holder) end
    return entry.src ~= nil and entry.src ~= holder.src
end

-- 原版那條進了組就接手簽名：之後的載體直接當重複丟掉，地圖的副本仍進同一組。
function NavCore.clash(ex, holder, street)
    local group = ex.groupOf[holder]
    if not group then
        group = { holder }
        ex.groupOf[holder] = group
        ex.groups[#ex.groups + 1] = group
    end
    for i = 1, NavCore.isOfficialRow(ex, street) and 0 or #group do -- 同一張圖重複的列只留第一條，不重複吃額度
        if group[i].src == street.src and sigOf(group[i].pts) == sigOf(street.pts) then return end
    end
    group[#group + 1] = street
    ex.groupOf[street] = group
    if NavCore.isOfficialRow(ex, street) then ex.seenSig[sigOf(street.pts)] = street end
end

-- 官方列（原版容器、整包認證過的載體）已經有同簽名的列在 holder。
function NavCore.officialArrived(ex, holder, street)
    if not NavCore.isOfficialRow(ex, holder) then
        NavCore.clash(ex, holder, street)
    elseif street.pushed then
        NavCore.dropStreet(ex, street)
        ex.seenSig[sigOf(street.pts)] = holder
    end
end

-- row 是哪一條原版路的副本：先找整條點列逐點相同的（修正後真正要畫的優先，再比修正前）回 true；都沒有才退到只有
-- 簽名相同的，回 false（兩條路，不能互相代替：逐格拼起來，格界兩側可能差很遠、或沿格線走時兩邊都不畫）。
-- 這時全部容器已讀完，seenSig 指到的就是原版列（有的話）。簽名都對不上＝和原版無關，回 nil。
function NavCore.officialFor(ex, row)
    for pass = 1, 4 do
        local pts = pass % 2 == 1 and row.pts or ex.rawPts[row]
        local hit = pts and ex.seenSig[sigOf(pts)]
        if hit and NavCore.isOfficialRow(ex, hit) then
            local same = #pts == #hit.pts
            for i = 1, same and #pts or 0 do same = same and pts[i] == hit.pts[i] end
            if same or pass > 2 then return hit, same end
        end
    end
    return nil, false
end

-- 兩個版本能不能逐格拼成一條路：從頭走到尾，每次換到另一張圖的地都在同一個節點、換到同一張圖，拼起來才不會斷。
-- 兩端在地圖自己的地上可以不同（那裡只畫地圖那條），在別人的地上也要相同。對不上（地圖的修正讓路多穿過一張圖的地、
-- 在格界偏開）就不拼：兩條都留，地圖那條照舊整條畫。
function NavCore.sameHandovers(ex, official, row)
    local walks = {}
    for side = 1, 2 do
        local pts, runs, n, last = side == 1 and official.pts or row.pts, {}, 0, nil
        for i = 1, #pts - 2, 2 do
            local x1, y1, x2, y2 = pts[i], pts[i + 1], pts[i + 2], pts[i + 3]
            for j = 1, cellBoundaryTs(x1, y1, x2, y2, ex.tsBuf) - 1 do
                local t0, t1 = ex.tsBuf[j], ex.tsBuf[j + 1]
                if t1 - t0 > 1e-9 then
                    local t = (t0 + t1) * 0.5
                    local owner = ex.wof(floor((x1 + (x2 - x1) * t) / STREET_CELL), floor((y1 + (y2 - y1) * t) / STREET_CELL), nil)
                    if n == 0 or owner ~= last then
                        n, last = n + 1, owner
                        runs[n] = n == 1 and owner == row.src and ""
                            or quantKey(x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0) .. "@" .. tostring(owner)
                    end
                end
            end
        end
        runs[n + 1] = last == row.src and "" or quantKey(pts[#pts - 1], pts[#pts])
        walks[side] = table.concat(runs, "|")
    end
    return walks[1] == walks[2]
end

-- 一組撞在一起的路：原版那條收下，地圖的副本歸到它那條原版路（ex.copies，可能散在好幾組），全部歸完才 joinCopies。
-- 和原版無關的照舊先到先贏，但只和留下來的比：先到的那份沒佔地而丟掉時，後到的要補回來。
function NavCore.settle(ex, group)
    local held = {} -- 留下來的地圖路的簽名 → 那條是不是和原版無關
    for i = 1, #group do
        local row = group[i]
        if NavCore.isOfficialRow(ex, row) then
            if not row.pushed then NavCore.pushStreet(ex, row) end
        else
            local official, same = NavCore.officialFor(ex, row)
            local sig, raw = NavCore.rowSigs(ex, row)
            -- 沒經過自己的地就用不到這份副本；修正讓路避開自己的地時，原版那條仍會在那裡被裁掉，副本要留著
            local moved = not same or ex.rawPts[row] ~= nil
            if official and not (row.src and (sourceOwnsRoadCells(ex, row.src, row.pts)
                or moved and sourceOwnsRoadCells(ex, row.src, official.pts))) then
                NavCore.dropStreet(ex, row)
                -- 認證沒過的翻譯載體：原版沒有譯名時沿用它的，玩家照地圖上看到的名字仍搜得到
                if (same or sig == sigOf(official.pts)) and official.src == ex.officialDir
                    and not official.originalName and row.name ~= "" and row.name ~= official.name then
                    official.name, official.originalName = row.name, official.name
                end
            elseif not official then
                if row.pushed or held[sig] == nil and held[raw] == nil then
                    held[sig], held[raw] = true, true
                    if not row.pushed then NavCore.pushStreet(ex, row) end
                end
            elseif row.pushed or not held[sig] then
                held[sig], held[raw] = held[sig] or false, held[raw] or false
                local copies = ex.copies[official]
                if not copies then
                    copies = {}
                    ex.copies[official] = copies
                    ex.officials[#ex.officials + 1] = official
                end
                local at = #copies
                while at > 0 and copies[at].at > row.at do copies[at + 1], at = copies[at], at - 1 end -- 照讀到的先後
                copies[at + 1] = row
                if not (same and NavCore.sameHandovers(ex, official, row)) then ex.whole[official] = true end
            end
        end
    end
end

-- 畫的簽名、修正前的簽名（沒修正就相同）。
function NavCore.rowSigs(ex, row)
    local sig, raw = sigOf(row.pts), ex.rawPts[row]
    return sig, raw and sigOf(raw) or sig
end

-- 一條原版路和它全部的副本。每一份都對得上才逐格拼；有一份對不上就各畫各的，副本照舊先到先贏
-- （簽名相同只留一份；封了路的一定留，它自己的地上封不封由它決定）。
function NavCore.joinCopies(ex, official)
    local copies, twins, kept = ex.copies[official], { official }, {}
    for i = 1, #copies do
        local row = copies[i]
        local sig, raw = NavCore.rowSigs(ex, row)
        if ex.whole[official] and not row.segRemoved and (kept[sig] or kept[raw]) then
            NavCore.dropStreet(ex, row)
        else
            kept[sig], kept[raw] = true, true
            official.kin, row.kin, ex.hasKin = official, official, true
            twins[#twins + 1] = row
            if not row.pushed then NavCore.pushStreet(ex, row) end
        end
    end
    if not ex.whole[official] then ex.twins[official] = twins end
end

-- 整包認證通過的載體，把認證期間撞到非原版列而先擱著的街道補進來，一次一條。
function NavCore.settleHeld(ex, row, legacy)
    row.canonicalSrc = ex.officialDir
    local oldSig = sigOf(row.pts)
    local old = legacy and ex.seenSig[oldSig]
    if legacy then row.pts, row.width = NavCore.copyPoints(legacy.pts), legacy.width end
    local sig = sigOf(row.pts)
    local holder = ex.seenSig[sig]
    if holder then
        NavCore.officialArrived(ex, holder, row)
    else
        NavCore.pushStreet(ex, row)
        ex.seenSig[sig] = row
    end
    if old and not NavCore.isOfficialRow(ex, old) then -- 地圖帶的舊版那條，現行簽名不同也要一起結算
        local official = holder and NavCore.isOfficialRow(ex, holder) and holder or row
        NavCore.clash(ex, old, official)
        ex.seenSig[oldSig] = official
    end
end

function NavCore.copyPoints(points)
    local pts = {}
    for i = 1, #points do pts[i] = points[i] end
    return pts
end

-- 壓縮後、套 RoadPatch 前把配對換成序號（applyRoadPatches 換掉表但保留 1..#streets 的序號）。
function NavCore.linkTwins(ex)
    local at = {}
    for i = 1, ex.outN do at[ex.out[i]] = i end
    for _, group in pairs(ex.twins) do
        local twins = {}
        for k = 1, #group do twins[k] = at[group[k]] end
        for k = 1, #group do group[k].twins = twins end
    end
    for i = 1, ex.outN do
        local row = ex.out[i]
        if row.kin then row.kin = at[row.kin] end
    end
end

-- 容器整包認證通過後才把舊版點列換成現行官方幾何（未通過＝保留原始資料）。換算後若同一條
-- 現行街道已由別的容器抽出（官方與載體同時載入），丟棄這份，免得 applyRoadPatches 見到
-- 同指紋兩次而整包判不符；丟棄的列在抽取結束時壓縮。撞到的是地圖 MOD 的副本就配對。
local function applyLegacyUpgrades(ex, entry)
    local ups = entry.ups
    for k = 1, entry.upN, 2 do
        local street, legacy = ex.out[ups[k]], ups[k + 1]
        local sig = sigOf(legacy.pts)
        local holder = sig ~= sigOf(street.pts) and ex.seenSig[sig] or nil
        if not (holder and NavCore.isOfficialRow(ex, holder)) then
            street.pts, street.width = NavCore.copyPoints(legacy.pts), legacy.width
            ex.seenSig[sig] = holder or street
        end
        if holder then NavCore.officialArrived(ex, holder, street) end
    end
    logf("legacy", string.format(
        "street carrier %s certified after upgrading %d previous-official street geometries",
        tostring(entry.src or "(by index)"), floor(entry.upN / 2)))
end

local function compactDropped(ex)
    local w = 0
    for i = 1, ex.outN do
        local street = ex.out[i]
        if not street.dropped then
            w = w + 1
            ex.out[w] = street
        end
    end
    for i = w + 1, ex.outN do ex.out[i] = nil end
    ex.outN, ex.dropped = w, 0
end

local function stepExtract(ex)
    local done = 0
    while done < EXTRACT_STREETS_PER_TICK do
        local entry = ex.list[ex.li]
        if not entry then
            while ex.groups[ex.gi] do
                if done >= EXTRACT_STREETS_PER_TICK then return false end
                local group = ex.groups[ex.gi]
                NavCore.settle(ex, group)
                ex.gi, done = ex.gi + 1, done + #group
            end
            while ex.officials[ex.oi] do
                if done >= EXTRACT_STREETS_PER_TICK then return false end
                local official = ex.officials[ex.oi]
                NavCore.joinCopies(ex, official)
                ex.oi, done = ex.oi + 1, done + #ex.copies[official]
            end
            if ex.dropped > 0 then compactDropped(ex) end
            if ex.hasKin then NavCore.linkTwins(ex) end
            return true
        end
        local streets = entry.streets
        if not streets then
            streets = getStreets(entry.data)
            entry.streets, entry.n, entry.outStart = streets, streets:size(), ex.outN
            entry.official = entry.src ~= nil and entry.src == ex.officialDir and not entry.supplement
            entry.cert = ex.patch and ex.officialDir and not entry.repeated and not entry.supplement
                and entry.src ~= ex.officialDir
            entry.hits, entry.hitSet = 0, entry.cert and {} or nil
        end
        if ex.si >= entry.n then
            if entry.cert and entry.hits == ex.patch.geometryCount and not entry.certified then
                for i = entry.outStart + 1, ex.outN do ex.out[i].canonicalSrc = ex.officialDir end
                if entry.upN then applyLegacyUpgrades(ex, entry) end
                entry.certified = true
            end
            local at = entry.heldAt or 1
            local held = entry.certified and entry.held and entry.held[at]
            if held then
                NavCore.settleHeld(ex, held, entry.heldLegacy[at])
                entry.heldAt, done = at + 1, done + 1
            else
                entry.streets, entry.data, entry.hitSet, entry.ups = nil, nil, nil, nil
                entry.held, entry.heldLegacy = nil, nil
                ex.li, ex.si = ex.li + 1, 0
            end
        else
            local st = streets:get(ex.si)
            ex.si, done = ex.si + 1, done + 1
            ex.processedStreetCount = ex.processedStreetCount + 1
            if ex.processedStreetCount > MAX_PROCESSED_STREETS then
                error("processed street limit exceeded")
            end
            local n = st:getNumPoints()
            if n > MAX_POINTS_PER_STREET then error("street point limit/geometry invalid") end
            if n < 2 then
                entry.cert, entry.hitSet = false, nil
                if not logOnce.shortstreet then
                    logf("shortstreet", string.format(
                        "ignoring streets with fewer than 2 points (first source=%s, index=%d, points=%d)",
                        entry.src or "unknown", ex.si - 1, n))
                end
            else
                local originalName = st:getUntranslatedText() or ""
                local name = Core.streetDisplayName and Core.streetDisplayName(originalName, entry.src) or originalName
                local repair = not entry.supplement and Core.streetRepair and Core.streetRepair(st, entry.src, ex.si - 1)
                local replacement = repair and repair.replacementPoints
                local pointCount = replacement and #replacement / 2 or n
                local rawX0, rawY0 = st:getPointX(0), st:getPointY(0)
                local rawXL, rawYL = st:getPointX(n - 1), st:getPointY(n - 1)
                local rawSig = n .. ":" .. floor(rawX0 * 2 + 0.5) .. ":" .. floor(rawY0 * 2 + 0.5)
                    .. ":" .. floor(rawXL * 2 + 0.5) .. ":" .. floor(rawYL * 2 + 0.5)
                local x0 = replacement and replacement[1] or rawX0
                local y0 = replacement and replacement[2] or rawY0
                local xl = replacement and replacement[#replacement - 1] or rawXL
                local yl = replacement and replacement[#replacement] or rawYL
                local sig = pointCount .. ":" .. floor(x0 * 2 + 0.5) .. ":" .. floor(y0 * 2 + 0.5)
                    .. ":" .. floor(xl * 2 + 0.5) .. ":" .. floor(yl * 2 + 0.5)
                local holder = ex.seenSig[sig] or ex.seenSig[rawSig]
                if holder and not ex.seenSig[rawSig] then ex.seenSig[rawSig] = holder end
                if not NavCore.isRailroadStreet(originalName, rawX0, rawY0)
                    and (entry.cert or not holder or NavCore.contends(ex, entry, holder)) then
                    ex.pointReads = ex.pointReads + pointCount
                    if ex.pointReads > MAX_EXTRACT_POINTS then error("street extraction point limit exceeded") end
                    local pts = {}
                    for pi = 0, pointCount - 1 do
                        pts[pi * 2 + 1] = replacement and replacement[pi * 2 + 1] or st:getPointX(pi)
                        pts[pi * 2 + 2] = replacement and replacement[pi * 2 + 2] or st:getPointY(pi)
                    end
                    local width = repair and repair.replacementWidth or st:getWidth()
                    local fingerprint, upgrade
                    if entry.cert then
                        fingerprint = fingerprintOf(pts, width)
                        if fingerprint and not ex.patch.geometrySet[fingerprint] then
                            local current, legacy = legacyUpgrade(ex, fingerprint)
                            if current then fingerprint, upgrade = current, legacy end
                        end
                        if not fingerprint or not ex.patch.geometrySet[fingerprint]
                            or (entry.src and sourceOwnsRoadCells(ex, entry.src, pts)) then
                            entry.cert, entry.hitSet = false, nil
                        elseif not entry.hitSet[fingerprint] then
                            entry.hitSet[fingerprint] = true
                            entry.hits = entry.hits + 1
                        end
                    end
                    local usable = fingerprint ~= nil or (validStreetPoints(pts) and validWidth(width))
                    if not usable and not holder then error("street geometry/width invalid") end
                    if usable and (not holder or NavCore.contends(ex, entry, holder)) then -- 上面可能剛把 cert 判掉
                        if originalName == name then originalName = nil end
                        local street = {
                            name = name, src = entry.src, width = width, pts = pts,
                            originalName = originalName, searchable = true, at = ex.processedStreetCount,
                            repairIndex = repair and ex.si - 1 or nil, noJunction = repair and repair.noJunction or nil,
                        }
                        if replacement then ex.rawPts[street] = repair.expectedPoints end
                        local navCut = repair and repair.navCut
                        if navCut then -- 只從導航拿掉這幾段（0-based 段序；顯示照畫），NavCore 與 RoadPatch 共用 segRemoved
                            local removed = {}
                            for k = 1, #navCut do removed[navCut[k] + 1] = true end
                            street.segRemoved = removed
                        end
                        if not holder then
                            NavCore.pushStreet(ex, street)
                            ex.seenSig[sig], ex.seenSig[rawSig] = street, street
                            if upgrade and entry.cert then
                                local ups, upN = entry.ups or {}, entry.upN or 0
                                ups[upN + 1], ups[upN + 2] = ex.outN, upgrade
                                entry.ups, entry.upN = ups, upN + 2
                            end
                        elseif entry.official then
                            NavCore.officialArrived(ex, holder, street)
                        elseif entry.cert then -- 還沒整包通過，先擱著（settleHeld）
                            local held = entry.held or {}
                            held[#held + 1] = street
                            entry.held, entry.heldLegacy = held, entry.heldLegacy or {}
                            entry.heldLegacy[#held] = upgrade
                        elseif not NavCore.isOfficialRow(ex, holder) or sourceOwnsRoadCells(ex, entry.src, pts)
                            or sourceOwnsRoadCells(ex, entry.src, holder.pts) then
                            NavCore.clash(ex, holder, street) -- 原版已經收下，又沒佔地的（過時的翻譯載體）沒有用處
                        end
                    end
                end
            end
        end
    end
    return false
end

--------------------------------------------------------------------------------
-- 自訂道路併進路網（設計稿 1.4）：抽取完成後官方街道表留在 engine.baseStreets（RoadPatch
-- 已套、之後不改），每次建圖＝官方街道＋Core.roadsActive 的新快照。Core.navCustomRoadsChanged
-- 遞增 customRev；防抖 REBUILD_DELAY_MS 後另開 engine.pending 在背景建，服務中的 engine.graph
-- 與 state 一直保持 ready。建好且版本仍最新才換圖並清路線快取（導航中的下一幀重新要路線）；
-- 建到一半又改路＝舊結果丟掉、防抖後用新快照重建；失敗保留舊圖、這一版不再重試（改路才再試），
-- log 並告訴玩家一次。第一次建圖若因自訂道路失敗，退回只建官方街道。
-- 換世界（OnGameStart）丟掉 pending 與官方街道表。
--------------------------------------------------------------------------------
local REBUILD_DELAY_MS = 1000 -- 連續編輯、分段收到分享時只建最後一版

local function setBase(streets, wof, hide)
    local segments = 0
    for i = 1, #streets do segments = segments + #streets[i].pts / 2 - 1 end
    engine.baseStreets, engine.baseWof, engine.baseSegments, engine.baseHide = streets, wof, segments, hide
end

local function hasCustomRoads()
    if not Core.roadsActive then return false end
    local ok, list = pcall(Core.roadsActive, MAX_RAW_SEGMENTS)
    return ok and type(list) == "table" and list[1] ~= nil
end

-- 開一個 builder（錯誤往上拋，呼叫端 pcall）。withCustom＝false：只建官方街道（自訂道路害
-- 建圖失敗時的退路，不記 attemptRev）。roadsActive 的段數上限＝建圖硬上限扣掉官方段數。
local function newGraphBuilder(withCustom)
    local streets, custom, approachRev = engine.baseStreets, 0, nil
    if withCustom then
        engine.attemptRev = engine.customRev
        local entries = Core.roadsActive and Core.roadsActive(MAX_RAW_SEGMENTS - engine.baseSegments)
        if type(entries) == "table" then approachRev = engine.customRev end
        if type(entries) == "table" and entries[1] ~= nil then
            local base = streets
            streets = {}
            for i = 1, #base do streets[i] = base[i] end
            local skipped
            custom, skipped = NavCore.customStreets(entries, streets)
            if skipped > 0 then
                approachRev = nil
                logf("customskip" .. engine.customRev, string.format(
                    "skipped %d invalid custom roads", skipped))
            end
        end
    end
    local b = NavCore.newBuild(streets, engine.baseWof, engine.baseHide)
    b.customRev, b.customCount = engine.customRev, custom
    b.approachRev = approachRev -- 只有完整建圖才可放行；失敗時仍服務的舊圖或純官方退路不行
    if b.noJunctionMissing > 0 then
        logf("nojunction", string.format("street repair noJunction: %d listed streets have no matching repair;"
            .. " those pairs stay connected", b.noJunctionMissing))
    end
    return b
end

local function customBuildFailed(rev, err)
    logf("custombuild" .. rev, "graph build with custom roads failed; keeping previous roads: " .. tostring(err))
    if not (Core.navMessage and getText) then return end
    local text = getText("UI_MinidoracatMiniMap_RoadNavBuildFailed")
    for pn = 0, 3 do
        if getSpecificPlayer(pn) then Core.navMessage(pn, text, false) end
    end
end

-- 第一次建圖（抽取完成、讀不到官方街道但有自訂道路、或 failed 後改了路）。
-- 建圖輸入一條街都沒有＝沒有可導航路網，照舊 failed，不發布空 graph。
local function startGraphBuild()
    local ok, b = pcall(newGraphBuilder, true)
    if not ok then
        local customErr = b
        ok, b = pcall(newGraphBuilder, false)
        if ok then customBuildFailed(engine.customRev, customErr) end
    end
    if not ok then
        logf("buildinit", "graph init failed: " .. tostring(b))
        engine.state, engine.builder = "failed", nil
    elseif #b.streets == 0 then
        logf("empty", "no usable streets extracted")
        engine.state, engine.builder = "failed", nil
    else
        engine.builder, engine.state = b, "building"
    end
end

-- 讀得到官方街道的地圖實例（getStreetsAPI／getStreetDataCount 出處見檔頭）；都沒有回 nil
local function officialStreetsInner()
    local function count(inner)
        local api = inner and inner.mapAPI
        if not api then return 0 end
        local ok, n = pcall(function() return api:getStreetsAPI():getStreetDataCount() end)
        return ok and type(n) == "number" and n or 0
    end
    if count(ISWorldMap_instance) > 0 then return ISWorldMap_instance end
    for pn = 0, 3 do
        local mm = getPlayerMiniMap and getPlayerMiniMap(pn)
        if count(mm and mm.inner) > 0 then return mm.inner end
    end
    return nil
end

-- 拋掉圖與自訂道路狀態、切到 state（之後照常冷啟動／抽取）。
local function dropGraph(state)
    engine.state, engine.graph, engine.pending, engine.altJob = state, nil, nil, nil
    engine.baseStreets, engine.baseEmpty = nil, nil
    for key in pairs(navRoutes) do navRoutes[key] = nil end
    for key in pairs(navQueries) do navQueries[key] = nil end
    for key in pairs(navDetours) do navDetours[key] = nil end
end

-- 非 extracting／building 時每 tick 一次：nodata 的自訂道路圖、官方街道補上後重抽、背景重建。
local function customTick()
    local state = engine.state
    if state == "idle" then
        -- 這張地圖讀不到官方街道（nodata，許多 MOD 地圖沒有 streets.xml）：有自訂道路就只用它們建圖
        if engine.nodata and engine.nodataRev ~= engine.customRev then
            engine.nodataRev = engine.customRev
            if hasCustomRoads() then
                engine.baseEmpty = true
                setBase({}, nil, nil)
                startGraphBuild()
            end
        end
        return
    end
    if state == "ready" and engine.baseEmpty then
        -- 冷啟動時先探測到空的那一側（09-05 MP 回報）：另一側其實有官方街道就改抽官方街道
        engine.probeTick = (engine.probeTick or 0) + 1
        if engine.probeTick >= 60 then
            engine.probeTick = 0
            local inner = officialStreetsInner()
            local ok, ex = false, nil
            if inner then ok, ex = pcall(beginExtract, inner.mapAPI) end
            if ok and ex then
                dropGraph("extracting")
                engine.extract, engine.nodata = ex, nil
                return
            end
        end
    end
    local p = engine.pending
    if p then
        if p.customRev ~= engine.customRev then
            engine.pending = nil
            return
        end
        local ok, done = pcall(NavCore.step, p, STEP_BUDGET)
        if not ok then
            engine.pending = nil
            customBuildFailed(p.customRev, done)
        elseif done then
            engine.pending, engine.graph = nil, p.graph
            local large = p.graph.nodeCount >= LARGE_GRAPH_NODES
            engine.altJob = large and NavCore.newAltJob(p.graph) or nil
            -- 小路網：清掉全部快取，下一次查詢同步照新圖算。大路網照新圖算要好幾個 tick，清掉會讓行駛中的
            -- AutoDrive 拿到 building 而交還控制：有路線的格子留著舊線、標 stale，下一次查詢就照新圖重算
            for key, rs in pairs(navRoutes) do
                if large and rs.route then rs.stale = true else navRoutes[key] = nil end
            end
            for key in pairs(navQueries) do navQueries[key] = nil end
            for key in pairs(navDetours) do navDetours[key] = nil end -- 舊圖算的改道不准再 commit（快取格可能沒換）
            logf("rebuilt" .. p.customRev, string.format("graph rebuilt with %d custom roads: %d nodes, %d snap segs",
                p.customCount, p.graph.nodeCount, p.graph.segCount))
        end
        return
    end
    if not engine.baseStreets or engine.attemptRev == engine.customRev
        or getTimestampMs() < (engine.rebuildAt or 0)
    then
        return
    end
    if engine.baseEmpty and not hasCustomRoads() then
        -- 沒有官方街道的地圖刪光了自訂道路：回到 nodata，跟從沒畫過路一樣
        dropGraph("idle")
        engine.nodata, engine.nodataRev = true, engine.customRev
    elseif state == "ready" then
        local ok, b = pcall(newGraphBuilder, true)
        if ok then engine.pending = b else customBuildFailed(engine.customRev, b) end
    else
        startGraphBuild() -- failed（含零官方街道）：改了路就重來
    end
end

-- 純路網計算在暫停時也要推進：SP 大地圖預設會暫停；其餘狀態 O(1) 早退。
Events.OnTickEvenPaused.Add(function()
    if engine.state == "extracting" then
        if not engine.extract.wof then
            local winner, winnerErr = makeWinnerOf()
            if not winner then
                logf("winner", "map priority unavailable; routing disabled: " .. tostring(winnerErr))
                engine.state, engine.extract = "failed", nil
                return
            end
            engine.extract.wof = winner
        end
        local ok, done = pcall(stepExtract, engine.extract)
        if not ok then
            logf("extract", "street extract failed: " .. tostring(done))
            engine.state = "failed"
            engine.extract = nil
        elseif done then
            local ex = engine.extract
            engine.extract = nil
            if ex.outN > 0 then
                engine.searchState = ex.omittedSearchNames > 0 and "degraded" or "ok"
                if ex.omittedSearchNames > 0 then
                    logf("searchdegraded", string.format(
                        "street search degraded: %d over-limit names omitted",
                        ex.omittedSearchNames))
                end
                -- 抽取完整結束後、index 與 builder 之前一次性套 patch。runtime 不讀
                -- XML／不算 SHA；只比 generated full-q2-geometry+width set。任何
                -- mismatch/conflict 都只 log，applyRoadPatches preflight 保證 ex.out
                -- 仍是完全未修改的 raw 表。
                -- pcall 第二回傳：成功時＝applied 布林，拋錯時＝例外訊息
                local patchOk, applied, patchErr = pcall(
                    NavCore.applyRoadPatches, ex.out, ex.patch or MinidoracatMiniMapRoadPatches, ex.officialDir,
                    Core.streetDisplayName)
                if not patchOk then
                    engine.patchState = "raw"
                    logf("roadpatch", "patch exception; using raw streets: "
                        .. tostring(applied))
                elseif not applied then
                    engine.patchState = "raw"
                    logf("roadpatch", "patch skipped; using raw streets: "
                        .. tostring(patchErr))
                else
                    engine.patchState = "applied"
                    ex.outN = #ex.out
                end
            end
            -- 官方街道表留著（零官方街道時是空表）：自訂道路變動時拿它重建
            local hide = NavCore.hiddenRows(ex.out, Core.hiddenRoads and Core.hiddenRoads(), MinidoracatMiniMapRoadPatches)
            if hide then
                logf("hideroads", string.format("map packs hide parts of %d vanilla road lines from navigation", hide.count))
            end
            setBase(ex.out, ex.wof, hide)
            startGraphBuild()
            if ex.outN > 0 then
                -- 街名索引（_Search.lua 搜尋用）：每街 {name, low, x, y}（首點）——
                -- graph 只存 snap 段街名、沒有搜尋錨點，這裡留輕量索引。
                -- low＝建索引時一次性小寫（review：搜尋端每鍵對 1100 條 lower()
                -- 是每鍵 1100 次字串配置，移到這裡攤平為一次）。
                -- index 與 builder 共用同一 wof；索引逐 nonremoved segment 套與
                -- stepGate 相同的 cell winner，錨點取第一個實際保留子段起點。
                -- 街道也用 builder 那份（官方的排最前面、順序相同）：別的版本封掉的那截已經拿掉（NavCore.hideParts）
                local wof, rows = ex.wof, engine.builder and engine.builder.streets or ex.out
                -- sidx.gone＝整條被藏掉的路（英文小寫名與首點鍵），_Search.lua 的烘焙英文表不再補它
                local sidx, indexTs = {}, {}
                local sn = 0
                for i = 1, ex.outN do
                    local st = rows[i]
                    local ax, ay = NavCore.streetIndexAnchor(st, wof, indexTs, rows)
                    if hide and hide[i] and not ax then
                        sidx.gone = sidx.gone or {}
                        sidx.gone[(st.originalName or st.name or ""):lower()] = true
                        sidx.gone[floor(st.pts[1]) * 100000 + floor(st.pts[2])] = true
                    end
                    -- 同一條路只列一筆：前面那個版本（原版優先）有路，而且這筆的名字用它都查得到，就不列
                    local twins = st.twins or st.kin and { st.kin, i }
                    for k = 1, ax and twins and #twins or 0 do
                        local twin = rows[twins[k]]
                        if twin == st then break end
                        if (st.name == twin.name or st.name == twin.originalName)
                            and (not st.originalName or st.originalName == twin.name or st.originalName == twin.originalName)
                            and NavCore.streetIndexAnchor(twin, wof, indexTs, rows) then
                            ax = nil
                            break
                        end
                    end
                    if ax then
                        sn = sn + 1
                        sidx[sn] = {
                            name = st.name, low = st.name:lower(), x = ax, y = ay,
                            sourceDir = st.src,
                            originalLow = st.originalName and st.originalName:lower() or nil,
                        }
                    end
                end
                engine.streetIndex = sidx
            end
        end
        return
    end
    if engine.state ~= "building" then
        customTick()
        return
    end
    local b = engine.builder
    local ok, done = pcall(NavCore.step, b, STEP_BUDGET)
    if not ok then
        engine.builder = nil
        if b.customCount > 0 then
            -- 自訂道路害建圖失敗：告訴玩家，改建只有官方街道的圖
            customBuildFailed(b.customRev, done)
            local fbOk, fb = pcall(newGraphBuilder, false)
            if fbOk and #fb.streets > 0 then
                engine.builder = fb
                return
            end
        end
        logf("build", "graph build failed: " .. tostring(done))
        engine.state = "failed"
        return
    end
    if done then
        engine.graph = b.graph
        engine.builder = nil
        engine.state = "ready"
        local g = engine.graph
        engine.altJob = g.nodeCount >= LARGE_GRAPH_NODES and NavCore.newAltJob(g) or nil
        logf("ready", string.format("graph ready: %d nodes, %d snap segs, %d road pieces",
            g.nodeCount, g.segCount, g.compCount or 0))
        -- 上限告警：節點與段數接近 key 空間（graphNode／gateEmit 超過就建圖失敗）時至少可診斷
        if g.nodeCount > MAX_GRAPH_NODES * 0.9 then
            logf("limits", string.format(
                "graph near key-space limits: %d nodes, %d segs", g.nodeCount, g.segCount))
        end
    end
end)

-- 引擎啟動（設目標後首個繪製幀；同步部分只做容器蒐集，重活分幀）。
-- nodata（該實例容器空）：state 維持 idle、engine.nodata=true（_Search 據此顯示
-- 「無結果」而非「載入中」），冷卻 1 秒後可再探測。冷卻**存在 inner 上**
-- （`_minidoracatNavRetryAt`）而非模組 local：同幀多表面（分割畫面 per-player
-- 小地圖／世界地圖＋小地圖）共用一個 deadline 時，空側每次到期先推 deadline
-- 就把滿側永久擋在門外（codex review）；inner 隨世界重建，換世界不需重置。
-- 無街道地圖（多數 MOD 地圖無 streets.xml）代價＝每個 inner 每秒兩次 bridge
-- 探測。getTimestampMs 出處 LuaManager.java:9267-9274（節流範本 forageServer.lua:456-460）
-- test:nav-kick:start（scripts/test_nav_kick.lua 抽本區段；依賴 engine/beginExtract/logf/getTimestampMs 由 prelude 注入）
local function kickEngine(inner)
    if engine.state ~= "idle" then return end
    local mapAPI = inner and inner.mapAPI
    if not mapAPI then return end
    local now = getTimestampMs()
    if now < (inner._minidoracatNavRetryAt or 0) then return end
    local ok, ex, retry = pcall(beginExtract, mapAPI)
    if not ok or not ex then
        if not ok then
            logf("acquire", "street acquire failed: " .. tostring(ex))
        elseif retry == true then -- pcall 失敗時第三回傳是 stack trace，只認 true
            inner._minidoracatNavRetryAt = now + 1000
            engine.nodata = true
            return
        end
        engine.state, engine.nodata = "failed", nil -- 終態，不得殘留 nodata 遮住 failed
        return
    end
    engine.extract, engine.state, engine.nodata = ex, "extracting", nil
end
-- test:nav-kick:end

-- test:nav-invalidate:start（scripts/test_nav_api.lua 抽本區段：快取失效兩處要一併撤銷 v11 待接受的改道）
-- 世界生命週期重置：PZ 同一程序回主選單再進另一存檔時 client Lua 不重載，
-- 引擎單例會把上一世界的 graph／failed 終態帶進新世界（幽靈路網或永久直線）
Events.OnGameStart.Add(function()
    engine.state, engine.extract, engine.builder, engine.graph = "idle", nil, nil, nil
    engine.nodata = nil
    -- 自訂道路：pending 與官方街道表屬上一世界；customRev 不歸零（新世界的道路由 Roads 重新通知）
    engine.pending, engine.baseStreets, engine.baseWof, engine.baseSegments, engine.baseHide = nil, nil, nil, nil, nil
    engine.baseEmpty, engine.attemptRev, engine.nodataRev, engine.probeTick = nil, nil, nil, nil
    engine.patchState = "raw"
    engine.searchState = "ok"
    engine.streetIndex = nil
    for pn in pairs(navRoutes) do navRoutes[pn] = nil end
    for pn in pairs(navDetours) do navDetours[pn] = nil end
    for key in pairs(navQueries) do navQueries[key] = nil end
    engine.altJob = nil
    -- 換世界＝預覽整筆丟棄（含開關本身）：新世界的行程與路網都是另一套，
    -- 留著舊段等於在新地圖上畫幽靈線
    for pn in pairs(navPreview) do navPreview[pn] = nil end
    for k in pairs(logOnce) do logOnce[k] = nil end
end)

-- 活動目標換掉或取消一律經這裡（_Itinerary notify／guide 呼叫 Core.navInvalidateRoute，不看有沒有快取）
local function clearRoute(pn)
    navRoutes[pn] = nil
    navDetours[pn] = nil
    navQueries[pn] = nil
end
Core.navInvalidateRoute = clearRoute
-- test:nav-invalidate:end

-- 路線狀態收斂（繪製幀＋OnTick 維護各一條路徑，便宜路徑優先）：target 消失→清；
-- target 變更→重算；增量投影更新行進進度（progressIdx/progX/progY 供裁切繪製），
-- 偏航 >12 格 → 3s 冷卻重算；無路狀態→位移 64 格才重試。目標投影由 _Itinerary
-- 維護，本函式一律以 target 座標與 route 錨點比對收斂，不需要任何寫入通知。
-- key：自己的目標＝pn（數字）；陣營分享目標＝"pn:作者"（字串）——同表混 key
-- test:nav-cache:start（scripts/test_nav_api.lua 抽本區段跑快取／偏航回歸測試）
-- 兩端 approach（越野接線）的權重：徒步 ×3（穿田是合理捷徑）、車上 ×12（車過不了
-- 樹林／圍籬）。2026-09-02 Carpenter Test Road 實爆：目標離該路 3 格、離 Dixie 64 格，
-- ×3 讓「Dixie 上 45 格＋越野 64 格」勝過「繞 KY-60 的 270 格正規路線」，AutoDrive
-- 只能拒啟動（起點太遠）。權重由呼叫端（手上已有 playerObj）算好傳入、記進快取；
-- 上下車換檔＝快取失效立刻重算（不吃冷卻）。
local function approachWeightFor(playerObj)
    return playerObj:getVehicle() and 12 or 3
end
-- v6 行程：活動段「確定」無路／尋路失敗才通知主檔（契約 6.3：暫時未就緒不等於
-- noroad/failed，所以 pending／extracting／building 一律不進來）。
-- **只有非繪製呼叫端可以通知**：主檔會據此暫停行程並存檔，那是狀態變更，
-- 不得由繪製幀觸發（契約 6.1：兩張圖開幾張、重繪幾次都不可改變行程）。
-- 因此 ensureRoute 多一個 notify 旗標——OnTick 的活動段維護與 addon 查詢面
-- （requestRoute）傳 true，drawOneRoute 不傳；requestDetour 只回報該次改道結果。
-- 收斂條件三層：只認數字 key（分享路線的 "pn:作者" 字串 key 不是行程）、
-- 主檔掛得出回呼、且該座標仍是目前活動目標（addon 查非活動目標時不得誤報）。
-- 是否暫停由 _Itinerary 按 phase 判定，本檔只驗活動目標座標。離線測試切片中
-- Core 是未定義全域＝nil，整個通知靜默略過。
local function navLegResult(key, tx, ty, state)
    if type(key) ~= "number" or not (Core and Core.navRouteResult) then return end
    local t = Core.navGetTarget and Core.navGetTarget(key)
    if not t or t.x ~= tx or t.y ~= ty then return end
    Core.navRouteResult(key, state)
end
-- 查詢結果寫進路線快取（同步算完與背景查詢收尾共用）。回 (route, state) 同 ensureRoute。
local function routeInstall(key, q, tx, ty, px, py, weight, notify, now)
    if q.err then
        -- 內部例外（路網或候選資料壞了、A* 出錯）同工作量超過上限：這次當無路，走遠或換目標再算。
        -- 不停用整局導航：以前會停到重進存檔（玩家回報「找不到道路，換個檔再回來又好了」）
        logf("queryerr", "route search error; treated as no route: " .. tostring(q.err))
    end
    local route = q.route
    if route then
        route.patchState = engine.patchState
        navRoutes[key] = { state = "ok", route = route, tx = tx, ty = ty,
            progressIdx = 1, progX = route.sx, progY = route.sy, lastBuildMs = now,
            buildX = px, buildY = py, approachWeight = weight }
        return route
    end
    -- noroad 首次記 log：MP 實測曾因零診斷輸出無法區分「snap 失敗／A* 斷連／
    -- 繪製剔除」——不 log 就是診斷黑洞
    logf("noroad" .. tostring(key), string.format(
        "no route: player(%d,%d) target(%d,%d)%s - straight-line flag fallback",
        floor(px), floor(py), floor(tx), floor(ty),
        q.exhausted and " (search work limit reached)" or q.err and " (search error)" or ""))
    navRoutes[key] = { state = "noroad", tx = tx, ty = ty,
        failX = px, failY = py, approachWeight = weight, notified = notify == true }
    if notify then navLegResult(key, tx, ty, "noroad") end
    return nil
end
-- 第 7 參 pn（可省，v13）：自訂道路遮罩用的玩家槽位。不傳＝從 key 推（數字 key 本身；分享路線 "pn:作者" 取冒號前）；
-- 召喚的 "from:<pn>" 推不出槽位，由 requestRouteFrom 帶入。
-- 大路網（LARGE_GRAPH_NODES 以上）：這一幀先算 QUERY_SYNC_WORK，沒算完的交給 queryTick 分幀，算完前同目標同權重
-- 的舊線照常回（AutoDrive 行駛中拿到非 ok 會立刻交還控制），沒有舊線回 (nil, "building")。
local function ensureRoute(key, target, px, py, weight, notify, pn)
    local rs = navRoutes[key]
    if not target then
        if rs or navQueries[key] then clearRoute(key) end
        return nil
    end
    if engine.state ~= "ready" then return nil end -- extracting/building/failed：先畫直線旗標
    local now = getTimestampMs()
    local pq = navQueries[key]
    if pq and (pq.tx ~= target.x or pq.ty ~= target.y or pq.weight ~= weight) then
        navQueries[key], pq = nil, nil -- 換了目標或權重：背景查詢作廢
    end
    local same = rs and rs.tx == target.x and rs.ty == target.y and rs.approachWeight == weight
    if same then
        if rs.state == "noroad" then
            -- 背景收尾的無路（queryTick 不通知，標 deferredNotify）：下一次非繪製查詢先通知一次，不看走了多遠、
            -- 也不看是否已在重算——開查詢之後走超過 NOROAD_RETRY_DIST 會直接重算、又進背景，而繪製幀（不帶 notify）
            -- 常比 legStep 先到、先開了重算，排在下一行之後就一路開車都通知不到
            if notify and rs.deferredNotify and not rs.notified then
                rs.notified = true
                navLegResult(key, target.x, target.y, "noroad")
            end
            if pq then return nil, "building" end -- 無路重試正在背景算
            local fdx, fdy = px - rs.failX, py - rs.failY
            if fdx * fdx + fdy * fdy < NOROAD_RETRY_DIST * NOROAD_RETRY_DIST then
                if notify and not rs.notified then
                    rs.notified = true
                    navLegResult(key, target.x, target.y, "noroad")
                end
                return nil
            end
        elseif rs.route then
            -- 每幀增量投影（±12 段窗，O(25) 投影＝便宜）：progressIdx 單調前進
            -- 為主，投影點是繪製裁切起點——不更新會畫回頭線（codex/claude）
            -- relocate＝背景算完剛換上：起點是開查詢時的位置，整條找一次目前進度
            local d, idx, qx, qy = NavCore.distToRoute(rs.route, px, py, rs.progressIdx or 1,
                rs.relocate and huge or nil)
            rs.progressIdx, rs.progX, rs.progY, rs.relocate = idx, qx, qy, nil
            -- snapDist 隨每次查詢刷新成「當下玩家→路線最近點」（就是上一行的偏航 d）：
            -- 沿用快取時建圖當下的值會低報實際接線長度；而拿「玩家→pts[1]」當接線長
            -- （2026-09-02 AutoDrive 實爆）在沿線前進 100 格後停車再啟動會報 100——
            -- 車就在線上卻被 addon 當「起點太遠」拒啟動。首算時 progressIdx=1、
            -- d＝到首點距離，兩種定義相同；之後只有投影距離才是要越野接線的長度。
            rs.route.snapDist = d
            if pq then return rs.route end -- 重算正在背景算：沿用舊線
            -- stale＝大路網換了新圖（自訂道路重建）：舊線先照用，馬上照新圖重算（不吃偏航、冷卻、位移閘門）
            if not rs.stale then
                -- 倒車退出首點後，s被夾0，舊線看不見新跑道；由擁有路網的這層重新snap。
                -- 只認投影仍在首段、沿反方向至少一個移動閾值；後段折返到附近不算。
                local behindStart = false
                local pts = rs.route.pts
                if idx == 1 and pts and #pts >= 4 then
                    local dx, dy = pts[3] - pts[1], pts[4] - pts[2]
                    local length2 = dx * dx + dy * dy
                    local along = (px - pts[1]) * dx + (py - pts[2]) * dy
                    behindStart = length2 > 1e-12 and along < 0
                        and along * along >= REBUILD_MOVE_DIST * REBUILD_MOVE_DIST * length2
                end
                if d <= DEVIATION_DIST and not behindStart then return rs.route end
                if now - (rs.lastBuildMs or 0) < REBUILD_COOLDOWN_MS then return rs.route end
                -- 原地（或近乎原地）重算必得同一條線：snap 只看座標，位移不足時重跑
                -- A* 只是白燒＋換掉 table identity。深野外目標首點必遠、偏航恆成立，
                -- 沒這道閘就是每 3s 一條幾何相同的新表
                local mdx, mdy = px - (rs.buildX or px), py - (rs.buildY or py)
                if mdx * mdx + mdy * mdy < REBUILD_MOVE_DIST * REBUILD_MOVE_DIST then
                    return rs.route
                end
            end
        end
    elseif pq then
        return nil, "building" -- 新目標的第一條路線正在背景算
    end
    -- 重算（首算/target 變更/上下車換權重/偏航逾閾/無路重試）
    -- 分享路線的 key 是 "pn:作者"：自訂道路照接收者 pn 的遮罩
    if pn == nil then
        pn = key
        if type(key) == "string" then pn = tonumber(key:sub(1, (key:find(":", 1, true) or 1) - 1)) end
    end
    local g = engine.graph
    local q = NavCore.routeQuery(g, px, py, target.x, target.y, nil, nil, nil, weight, nil, nil, pn)
    if not NavCore.queryRun(q, g.nodeCount >= LARGE_GRAPH_NODES and QUERY_SYNC_WORK or huge) then
        navQueries[key] = { q = q, tx = target.x, ty = target.y, weight = weight, px = px, py = py, base = rs }
        if same and rs.route then return rs.route end
        return nil, "building"
    end
    return routeInstall(key, q, target.x, target.y, px, py, weight, notify, now)
end
-- 背景查詢（大路網）：每 tick 合計推進 QUERY_TICK_WORK，算完照同步路徑寫快取。開查詢之後快取被換掉（改道覆寫
-- 等）或換了路網＝結果過期、丟掉。OnTickEvenPaused 呼叫。
-- 分幀中的改道（v14 navDetours 帶 q 的）先推：AutoDrive 這時停在堵點等；算完留在原格，等消費者同參數再呼叫來取。
-- 寫完一筆快取就結束這個 tick。這裡不通知行程（routeInstall 不帶 notify，noroad 快取 notified＝false、標 deferredNotify）：
-- OnTickEvenPaused 比一般 OnTick 早、暫停時也跑，在這裡通知會搶在到站判定前把行程改成暫停
-- （docs/addon-api.md 6.6）；下一次非繪製查詢（legStep 的 ensureRoute）通知，不論玩家這期間走了多遠。
local function queryTick()
    local budget = QUERY_TICK_WORK
    for _, pd in pairs(navDetours) do
        local q = pd.q
        if q and not q.done then
            if budget <= 0 then return end
            local before = q.query and q.query.n or 0
            NavCore.queryRun(q, budget)
            budget = budget - ((q.query and q.query.n or before) - before)
        end
    end
    for key, pq in pairs(navQueries) do
        if budget <= 0 or engine.state ~= "ready" then return end
        local q = pq.q
        local before = q.query and q.query.n or 0
        local done = NavCore.queryRun(q, budget)
        budget = budget - ((q.query and q.query.n or before) - before)
        if done then
            navQueries[key] = nil
            if navRoutes[key] == pq.base and q.g == engine.graph then
                routeInstall(key, q, pq.tx, pq.ty, pq.px, pq.py, pq.weight, nil, getTimestampMs())
                local rs = navRoutes[key]
                if rs and rs.route then rs.relocate = true elseif rs then rs.deferredNotify = true end
                return
            end
        end
    end
end
-- 活動段終錨（目的地投影到路網的點＝路線最後一點，AutoDrive 判到站量的也是這一點）、終段半寬
-- 與終段單位方向：_Itinerary 判「車停在目的地旁的車道上」用（區段外掛成 Core.navRouteEnd）。
-- 方向讓判定分得出「站點在路旁」與「站點超出死路盡頭」；零長度路線沒有方向（回 nil）。
-- 只認為這個目標算出、仍有效的快取；否則回 nil，到站判定照舊只量目的地本身。
local function routeEnd(key, tx, ty)
    local rs = navRoutes[key]
    local route = rs and rs.tx == tx and rs.ty == ty and rs.route -- 只有 state=ok 的快取帶 route
    local widths = route and route.segWidth
    local width = widths and widths[#widths]
    if type(width) ~= "number" or type(route.ex) ~= "number" or type(route.ey) ~= "number" then
        return nil
    end
    local pts = route.pts
    local n = type(pts) == "table" and #pts or 0
    local ux, uy
    if n >= 4 then
        local dx, dy = pts[n - 1] - pts[n - 3], pts[n] - pts[n - 2]
        local length = sqrt(dx * dx + dy * dy)
        if length > 1e-6 then ux, uy = dx / length, dy / length end
    end
    return route.ex, route.ey, width * 0.5, ux, uy
end
-- test:nav-cache:end
Core.navRouteEnd = routeEnd

-- 第一次核對當前終錨；同一站偏航重算可以換路線，不能換站、換圖、換掃過的範圍。
do
    local seal = {}
    Core.navApproachClear = function(pn, token, stopId, ex, ey, tx, ty, pad, proof)
        local g = engine.graph
        if not token or engine.state ~= "ready" or not g or g.approachRev ~= engine.customRev
            or not Core.roadsReady or not Core.roadsReady(pn) or not Core.roadsVisible then return false end
        if proof ~= nil then
            if type(proof) ~= "table" or proof[seal] ~= g.approachId or proof.token ~= token or proof.pn ~= pn or proof.stopId ~= stopId
                or proof.ex ~= ex or proof.ey ~= ey or proof.tx ~= tx or proof.ty ~= ty or proof.pad ~= pad
            then return false end
            return true, proof
        end
        local rs = navRoutes[pn]
        local route = rs and not rs.stale and rs.route
        if not route or route.ex ~= ex or route.ey ~= ey or route.tx ~= tx or route.ty ~= ty then return false end
        local visible = Core.roadsVisible(pn)
        if not visible or not NavCore.clearApproach(g, route, visible, pad, pn) then return false end
        return true, { [seal] = g.approachId, token = token, stopId = stopId, pn = pn, ex = ex, ey = ey, tx = tx, ty = ty, pad = pad }
    end
end

-- 大路網的背景計算（純計算，SP 暫停看圖時也要推進）：先 ALT 地標，再路線查詢。地標算完才掛上 g.altD；
-- 失敗只是長程算路慢，不停用導航。換了路網的舊工作直接丟掉（換圖時另開新的）。
Events.OnTickEvenPaused.Add(function()
    if engine.state ~= "ready" then return end
    local job = engine.altJob
    if job and job.g ~= engine.graph then
        engine.altJob, job = nil, nil
    end
    if job and not engine.pending then -- 自訂道路背景重建中：這張圖快被換掉，先讓給重建
        local ok, done = pcall(NavCore.stepAlt, job, STEP_BUDGET)
        if not ok then
            engine.altJob = nil
            logf("alt", "route landmarks failed; long routes stay slower: " .. tostring(done))
        elseif done then
            engine.altJob = nil
            if job.D[8] then
                job.g.altD = job.D
                logf("altready", string.format("route landmarks ready (%d nodes)", job.g.nodeCount))
            end
        end
    end
    queryTick()
end)

-- 路線雙層線（深底＋亮青面，同旗標黑框色面美學；青色與自標金旗/分享青旗區分靠
-- 線形 vs 點形）。approach 段（玩家→進度投影點、終錨→目標）細半透明線＝非路網段。
local ROUTE_UNDER = { r = 0.0, g = 0.08, b = 0.12, a = 0.85, w = 5 }
local ROUTE_OVER = { r = 0.05, g = 0.86, b = 1.0, a = 0.9, w = 3 }
-- 分享路線樣式：底層固定深色；面層顏色跟作者旗色（Core.navShareColor 穩定
-- hash——單一分享者＝紅、多人自動輪色，與自己的青色主線明確區分），半透明
-- 細一階。per-author style 表快取（OnGameStart 隨 navRoutes 一併作廢無妨：
-- 表內容只依 author 名，跨世界重算結果相同）
local SHARED_UNDER = { r = 0.0, g = 0.06, b = 0.06, a = 0.5, w = 4 }
local sharedStyleCache = {}
local function sharedOverStyle(author)
    local st = sharedStyleCache[author]
    if not st then
        local cr, cg, cb = 1.0, 0.25, 0.25 -- 掛出缺席時退紅（單人語義）
        if Core.navShareColor then cr, cg, cb = Core.navShareColor(author) end
        st = { r = cr, g = cg, b = cb, a = 0.6, w = 2 }
        sharedStyleCache[author] = st
    end
    return st
end

-- 投影快取（模組級重用，單投影供雙 pass 共用——舊版兩 pass 各投影一次，
-- 跨界呼叫翻倍，claude/grok review）。UI 單執行緒，跨 inner 重用安全
local projX, projY = {}, {}
local wSampX, wSampY = {}, {} -- 抽樣點世界座標（段級剔除判定用；同上重用安全）

-- 世界視窗（uiToWorldX/Y 四角含等角旋轉，取 min/max 成軸對齊 bbox＋margin；
-- 原版用例 ISWorldMap.lua:917 右鍵座標同 API）：段世界 bbox 不相交＝跳過投影
local function drawRoutePolyline(inner, route, mapAPI, startIdx, startX, startY, styleU, styleO)
    local pts = route.pts
    local np = #pts / 2
    if np < 2 then return end
    local w, h = inner.width, inner.height
    -- ppu：兩軸向量長（等角投影下 X 位移同時貢獻 UI x/y，單取 x 低估 ~30%）
    local u0x = mapAPI:worldToUIX(startX, startY)
    local u0y = mapAPI:worldToUIY(startX, startY)
    local u8x = mapAPI:worldToUIX(startX + 8, startY)
    local u8y = mapAPI:worldToUIY(startX + 8, startY)
    local ppu = sqrt(dist2(u0x, u0y, u8x, u8y)) / 8
    if ppu < 1e-6 then return end
    local strideW = 3 / ppu
    -- 世界視窗 bbox：主檔 visibleWorldAABB（四角 uiToWorld 外接框；兩參
    -- uiToWorldY 的 centerWorldY 錯位參數經反編譯終審為死參——UIWorldMapV1
    -- :218-223 走 matrix overload（WorldMapRenderer.java:279-291）body 不用
    -- center，主檔 :2000-2007 同判且 Zone/POI 預裁同函式服役中）。margin 加
    -- strideW（抽樣段最長跨一個步長）；掛出缺席 → 不剔除（fail-open，UI
    -- clipSegment 仍保證畫面正確）
    local vminx, vmaxx, vminy, vmaxy
    if Core.visibleWorldAABB then
        vminx, vmaxx, vminy, vmaxy = Core.visibleWorldAABB(inner)
        local vm = strideW + 16
        vminx, vmaxx, vminy, vmaxy = vminx - vm, vmaxx + vm, vminy - vm, vmaxy + vm
    end
    local cull = vminx ~= nil
    -- 抽樣：只收集抽樣點世界座標（純 Lua 零跨界）；剔除與投影延後到段級
    local pn2 = 0
    local lx, ly = startX, startY
    local acc = 0
    wSampX[1], wSampY[1] = startX, startY
    pn2 = 1
    for i = startIdx + 1, np do
        local x, y = pts[i * 2 - 1], pts[i * 2]
        acc = acc + sqrt(dist2(lx, ly, x, y))
        if acc >= strideW or i == np then
            pn2 = pn2 + 1
            wSampX[pn2], wSampY[pn2] = x, y
            acc = 0
        end
        lx, ly = x, y
    end
    -- 段級剔除＋lazy 投影（2026-08-20 實測修正：舊實作是「點級哨兵」——AABB
    -- 只驗「該抽樣點的前一節」，false 卻同時砍掉以該點為端的前後兩條線；
    -- 「前一節離屏、後一節穿窗」時（拖動/縮放讓上一抽樣點跑遠）後一節被誤砍
    -- ＝路線中段消失。段級＝AABB 用相鄰抽樣點對（恰為實際畫的直線），命中才
    -- 投影、端點投影共享，離屏路段照舊零投影）
    local liveN = 0
    projX[1], projY[1] = nil, nil
    for k = 2, pn2 do
        projX[k], projY[k] = nil, nil
        local ax, ay, bx, by = wSampX[k - 1], wSampY[k - 1], wSampX[k], wSampY[k]
        local sminx, smaxx = ax, bx
        if sminx > smaxx then sminx, smaxx = smaxx, sminx end
        local sminy, smaxy = ay, by
        if sminy > smaxy then sminy, smaxy = smaxy, sminy end
        if not (cull and (smaxx < vminx or sminx > vmaxx or smaxy < vminy or sminy > vmaxy)) then
            if not projX[k - 1] then
                projX[k - 1] = mapAPI:worldToUIX(ax, ay)
                projY[k - 1] = mapAPI:worldToUIY(ax, ay)
            end
            projX[k] = mapAPI:worldToUIX(bx, by)
            projY[k] = mapAPI:worldToUIY(bx, by)
            liveN = liveN + 1
        end
    end
    for k = pn2 + 1, #projX do projX[k] = nil end -- 截尾（上次殘留）
    if cull and liveN == 0 and np - startIdx > 2
        and startX >= vminx and startX <= vmaxx and startY >= vminy and startY <= vmaxy then
        -- 剔除異常診斷：「起點投影在視窗內」卻整條剔光才算異常（AABB 語義若因
        -- 引擎版本漂移失效的症狀是「有路線但不畫」）。玩家把地圖平移去看別處時
        -- 全剔是正常行為，不 log（實測誤報教訓）
        logf("cullall", string.format(
            "route fully culled: view(%.0f..%.0f, %.0f..%.0f) route pts=%d",
            vminx, vmaxx, vminy, vmaxy, np - startIdx))
    end
    -- 雙 pass 畫線（clipSegment 取主檔零配置實作，經 Core 掛出共用單一來源）
    local clip = Core.clipSegment
    for pass = 1, 2 do
        local st = pass == 1 and (styleU or ROUTE_UNDER) or (styleO or ROUTE_OVER)
        for k = 2, pn2 do
            local ax, bxp = projX[k - 1], projX[k]
            if ax and bxp then
                local cx1, cy1, cx2, cy2
                if clip then
                    cx1, cy1, cx2, cy2 = clip(ax, projY[k - 1], bxp, projY[k], w, h)
                else
                    cx1, cy1, cx2, cy2 = ax, projY[k - 1], bxp, projY[k]
                end
                if cx1 then
                    inner:drawLine(nil, cx1, cy1, cx2, cy2, st.w, st.a, st.r, st.g, st.b)
                end
            end
        end
    end
end

local function drawApproach(inner, mapAPI, x1, y1, x2, y2, style)
    -- style 省略＝活動段原本的青色細線；預覽的未來段傳自己的淡樣式，共用同一條
    -- 投影／裁切路徑，不另開第二份繪製實作
    local ux1 = mapAPI:worldToUIX(x1, y1)
    local uy1 = mapAPI:worldToUIY(x1, y1)
    local ux2 = mapAPI:worldToUIX(x2, y2)
    local uy2 = mapAPI:worldToUIY(x2, y2)
    local clip = Core.clipSegment
    local cx1, cy1, cx2, cy2
    if clip then
        cx1, cy1, cx2, cy2 = clip(ux1, uy1, ux2, uy2, inner.width, inner.height)
    else
        cx1, cy1, cx2, cy2 = ux1, uy1, ux2, uy2
    end
    if cx1 then
        if style then
            inner:drawLine(nil, cx1, cy1, cx2, cy2,
                style.w, style.a, style.r, style.g, style.b)
        else
            inner:drawLine(nil, cx1, cy1, cx2, cy2, 1, 0.5, 0.05, 0.86, 1.0)
        end
    end
end

-- 依 key 畫一條路線（含行進裁切與 approach）；回傳是否有畫
local function drawOneRoute(inner, mapAPI, key, target, px, py, weight, styleU, styleO)
    local route = ensureRoute(key, target, px, py, weight, nil, nil) -- 參數傳齊：Kahlua 少傳的不保證是 nil
    if not route then
        -- 無路線（graph 空/建圖失敗/建置中/真 noroad）：畫玩家→目標直線
        -- （同 approach 樣式）——旗標之外至少有方向線（2026-08-20 使用者回饋
        -- 「沒有路徑也沒有斜線」；nearestSnap fallback 後 noroad 僅剩無街道
        -- 資料的極端，建置中 1-3 秒亦先給直線、ready 後自動換路線）
        drawApproach(inner, mapAPI, px, py, target.x, target.y)
        return false
    end
    local rs = navRoutes[key]
    local sIdx = rs and rs.progressIdx or 1
    local sX = rs and rs.progX or route.sx
    local sY = rs and rs.progY or route.sy
    drawRoutePolyline(inner, route, mapAPI, sIdx, sX, sY, styleU, styleO)
    drawApproach(inner, mapAPI, px, py, sX, sY)                     -- 玩家→進度投影
    drawApproach(inner, mapAPI, route.ex, route.ey, target.x, target.y) -- 終錨→目標
    return true
end

--------------------------------------------------------------------------------
-- 全程預覽（v6 多停靠點行程，契約 6.6「路線」節）：剩餘行程的分段形狀預覽。
-- 與活動段徹底分家——只讀 engine.graph、只寫自己的 navPreview[pn]；不進
-- ensureRoute／navRoutes，不呼叫 requestRoute／requestDetour，不把各段拼成
-- 一條 Follower 路線。活動路線的 table identity、progressIdx 與 detour 覆寫
-- 因此完全不受預覽影響。
-- 分段：玩家當下位置 → 第一個 pending → 其後每個 pending；行程上限 16 站＝
-- 最多 16 段。每個 OnTick 全域只算一段（A* 毫秒級，但 16 段同幀＝爆幀預算）。
-- 失效只認三件事：行程 revision、路網 identity（重建／換世界）、徒步/車上
-- approach 權重。玩家移動不失效：預覽是「之後要走的形狀」，實際出發時
-- ensureRoute 會從當下位置另取活動路線（契約：新段不沿用預覽的假定起點），
-- 而第一段每幀都被活動青線覆蓋在上面。
-- 失敗語意：預覽自己的 noroad／A* 例外只標預覽狀態＋log-once 診斷，不清掉正在
-- 行駛那段的快取、也不走 navLegResult（行駛中的行程不因未來段算不出來而暫停）。
-- test:nav-preview:start
local PREVIEW_MAX_SEGS = 16 -- 契約 6.2 首版行程上限 16 站
-- 淡青未來線（比活動段 ROUTE_OVER 細一階、半透明）＋深底：與活動青線同色系
-- 但明顯次級，兩者重疊時活動線壓在上面仍清楚可辨
local PREVIEW_UNDER = { r = 0.0, g = 0.06, b = 0.10, a = 0.45, w = 3 }
local PREVIEW_OVER = { r = 0.35, g = 0.78, b = 1.0, a = 0.45, w = 1 }

-- 多站預設顯示剩餘路段，啟用只在非繪製維護節拍。
-- 明確關閉綁目前角色；下次維護發現物件不同或槽位空才移除，不寫存檔。
-- 單站仍可手動開啟。
local previewOff = {}

-- 隱藏／未開啟的地圖也要能泵冷引擎：kickEngine 只要 inner.mapAPI 的 streets
-- 容器，不需要可見表面（同 _Search.lua winRefresh 的既有做法）。小地圖每次取
-- 當下實例（Recreate 會換 inner，存快照＝抱死容器）；世界地圖用單例。
-- 兩張地圖都還不存在（沙盒 AllowMiniMap 關而小地圖沒建成、這次進遊戲還沒按過 M）時改用主檔的隱藏街道容器
-- （Core.navStreetsHolder，載入鏈同世界地圖）：沒有它引擎會停在 idle，requestRoute 一直回 idle，
-- AutoDrive 按自駕等到逾時（2026-10-30 玩家回報）。
-- 本檔不 add/clearStreetData、不開關任何視窗、不碰玩家地圖狀態。
local function navKickAvailable(pn)
    if engine.state ~= "idle" then return engine.state end
    local mm = getPlayerMiniMap and getPlayerMiniMap(pn)
    local inner = mm and mm.inner
    if inner then kickEngine(inner) end
    if engine.state == "idle" and ISWorldMap_instance then
        kickEngine(ISWorldMap_instance)
    end
    if engine.state == "idle" and not inner and not ISWorldMap_instance and Core.navStreetsHolder then
        local hidden = Core.navStreetsHolder()
        if hidden then kickEngine(hidden) end
    end
    return engine.state
end

local function previewReset(pv)
    pv.segs, pv.total, pv.done, pv.dist = nil, 0, 0, 0
    pv.revision, pv.graph, pv.weight = nil, nil, nil
    pv.noroad = nil
    pv.state = "idle"
end

-- 重排分段（行程／路網／權重任一變動）：只收 pending 站，順序即行程順序。
-- 筆數用行程自己的 trip.count（契約 6.2 的衍生計數，已由主檔驗過連續槽），
-- 不用 # 猜長度。壞座標當場停收（NaN 進 A* 後所有距離比較恆為 false＝白跑
-- 整張路網）。
local function previewPlan(pv, trip, px, py, weight)
    local stops = trip.stops
    local segs, n = {}, 0
    local fx, fy = px, py
    local count = (type(stops) == "table" and type(trip.count) == "number")
        and trip.count or 0
    for i = 1, count do
        local s = stops[i]
        if type(s) == "table" and s.status == "pending" then
            if n >= PREVIEW_MAX_SEGS then break end
            local bx, by = s.x, s.y
            if type(bx) ~= "number" or bx ~= bx or type(by) ~= "number" or by ~= by then
                break
            end
            n = n + 1
            segs[n] = { ax = fx, ay = fy, bx = bx, by = by }
            fx, fy = bx, by
        end
    end
    pv.segs, pv.total, pv.done, pv.dist = segs, n, 0, 0
    pv.noroad = nil
    pv.revision, pv.graph, pv.weight = trip.revision, engine.graph, weight
    pv.state = n > 0 and "pending" or "idle"
end

-- 算一段。distance 逐段累加「路網長＋兩端接線」；沒算完的段一律不入帳，
-- 所以 done < total 時 distance 永遠是「已算出部分」而非完整門到門總長
-- （route.len 不含兩端 approach，契約明令不可直接當總距離）。
-- 大路網：一段的查詢每 tick 推進 QUERY_TICK_WORK，算完才入帳（seg.q 跨 tick 留著；換路網時 previewPlan 整份重排）。
local function previewSegment(pv, weight, pn)
    local seg = pv.segs[pv.done + 1]
    local g = engine.graph
    if not seg.q then
        seg.q = NavCore.routeQuery(g, seg.ax, seg.ay, seg.bx, seg.by, nil, nil, nil, weight, nil, nil, pn)
    end
    if not NavCore.queryRun(seg.q, g.nodeCount >= LARGE_GRAPH_NODES and QUERY_TICK_WORK or huge) then return end
    local route, aerr = seg.q.route, seg.q.err
    seg.q = nil
    if aerr then
        -- 只標預覽：不動引擎、不碰行程。done 維持真實完成數——把它推到 total
        -- 等於謊報進度，還會讓繪製端對沒算出的段畫出假直線
        logf("preview", "itinerary preview search error: " .. tostring(aerr))
        pv.state = "failed"
        return
    end
    seg.route = route or false
    if route then
        pv.dist = pv.dist + route.len
            + sqrt(dist2(seg.ax, seg.ay, route.sx, route.sy))
            + sqrt(dist2(route.ex, route.ey, seg.bx, seg.by))
    else
        -- 無路段：距離記直線估計（畫出來的就是這條手動指引線），狀態降 noroad。
        -- 這只是預覽診斷，不代表該站不可達，也不通知行程。
        pv.noroad = true
        pv.dist = pv.dist + sqrt(dist2(seg.ax, seg.ay, seg.bx, seg.by))
    end
    pv.done = pv.done + 1
    if pv.done >= pv.total then pv.state = pv.noroad and "noroad" or "ok" end
end

-- 回 true＝本 tick 的單段預算已用掉
local function previewStep(pn, pv)
    local playerObj = getSpecificPlayer(pn)
    local trip = playerObj and Core.navItineraryState and Core.navItineraryState(pn) or nil
    if not trip then -- 換角色／換世界／沒有行程：不留殘骸
        if pv.segs then previewReset(pv) end
        pv.state = "idle" -- 明寫：上一輪可能停在 disabled/failed，不得黏著
        return false
    end
    -- NavRoute 選項與既有導航 gate（GPS 道具）：路線本身被擋時預覽照算＝白燒
    -- A*，且畫面上也不該出現。兩者都是可恢復的外部條件，故用 disabled 而非
    -- failed（failed 專指本場尋路真的壞了）；條件一恢復下個 tick 就重排。
    -- 預覽兩張地圖共用：「顯示在」任一格開就照算，哪張地圖畫由 drawNavRoute 判
    if not Core.layerOn("navRoute")
        or (Core.navGateAllows and not Core.navGateAllows(pn, "draw"))
    then
        if pv.segs then previewReset(pv) end
        pv.state = "disabled"
        return false
    end
    if engine.state ~= "ready" then
        -- 舊段屬於已作廢的路網，先丟再說；idle 時順手泵一次冷引擎
        if pv.segs then previewReset(pv) end
        pv.state = engine.state == "failed" and "failed" or "idle"
        if engine.state == "idle" then navKickAvailable(pn) end
        return false
    end
    local weight = approachWeightFor(playerObj)
    if pv.revision ~= trip.revision or pv.graph ~= engine.graph or pv.weight ~= weight then
        previewPlan(pv, trip, playerObj:getX(), playerObj:getY(), weight)
    end
    if pv.state == "failed" or pv.done >= pv.total then return false end
    previewSegment(pv, weight, pn)
    return true
end

-- 活動段的非繪製維護（契約 6.1：進度／狀態更新只由非繪製處理）：兩張地圖都
-- 關著時沒有任何繪製幀，ensureRoute 不會被呼叫，「無路」「引擎壞了」就永遠
-- 發現不了，行程會卡在載入中。這裡按固定間隔泵一次：idle→冷啟動、
-- ready→ensureRoute(notify)、failed→通知一次。
-- approach 段不進來：契約 6.3 明令車已停在道路端點後不再尋路、不因無路重複
-- 暫停，只留直線指引。
local LEG_TICKS = 15 -- ~0.25s（繪製開著時本來就每幀收斂，這裡只是關圖時的兜底）
local legTick = 0
local function legStep(pn)
    local t = Core.navGetTarget and Core.navGetTarget(pn)
    if not t then return end
    local playerObj = getSpecificPlayer(pn)
    if not playerObj then return end
    local trip = Core.navItineraryState and Core.navItineraryState(pn)
    if trip and trip.phase == "approach" then return end
    if engine.state == "failed" then
        -- 確定失敗（extract／建圖／winner 任一種都收斂到這個終態；單次算路的例外只當無路）
        navLegResult(pn, t.x, t.y, "failed")
        return
    end
    if engine.state == "idle" then
        navKickAvailable(pn)
        return
    end
    if engine.state ~= "ready" then return end
    ensureRoute(pn, t, playerObj:getX(), playerObj:getY(), approachWeightFor(playerObj), true, nil)
end

-- 多站行程的預設啟用（非繪製路徑）：沒有狀態、沒被明確關閉、該槽有角色且
-- 行程有兩站以上就建狀態，之後由 previewStep 照既有節奏一段一段算。
local function previewAuto(pn)
    local playerObj = getSpecificPlayer(pn)
    if previewOff[pn] and previewOff[pn] ~= playerObj then
        previewOff[pn] = nil -- 換角色／換世界：關閉意願不跨角色沿用
    end
    if navPreview[pn] or previewOff[pn] or not playerObj then return end
    local trip = Core.navItineraryState and Core.navItineraryState(pn)
    if trip and type(trip.count) == "number" and trip.count >= 2 then
        navPreview[pn] = { state = "idle", total = 0, done = 0, dist = 0 }
    end
end

-- 活動段失敗會改行程狀態：保留 OnTick，在 _Itinerary 的到站判定之後處理。
Events.OnTick.Add(function()
    legTick = legTick + 1
    if legTick >= LEG_TICKS then
        legTick = 0
        for pn = 0, 3 do legStep(pn) end
    end
end)

-- 預覽是純計算；SP 暫停看圖也要持續排程，不推進站點或控制車輛。
local previewTick = 0
Events.OnTickEvenPaused.Add(function()
    previewTick = previewTick + 1
    if previewTick >= LEG_TICKS then
        previewTick = 0
        for pn = 0, 3 do previewAuto(pn) end
    end
    for pn, pv in pairs(navPreview) do
        if previewStep(pn, pv) then return end
    end
end)

local function previewSlot(pn)
    return type(pn) == "number" and pn == pn and pn % 1 == 0 and pn >= 0 and pn <= 3
end
-- 已算出的段是否仍屬「目前這一版行程＋目前這張路網」。編輯（含到站進度）到
-- 下一個 tick 重排之間必有空窗，讀取面與繪製面都得自己驗一次，否則會端出／
-- 畫出上一版 revision 的結果。權重不在此列：換車/下車只是同一版行程換條更合適
-- 的線，舊線仍是這版行程的形狀。
local function previewStale(pn, pv)
    local trip = Core.navItineraryState and Core.navItineraryState(pn)
    return not trip or pv.revision ~= trip.revision or pv.graph ~= engine.graph
end
-- UI：明確開／關剩餘行程預覽。關＝整筆丟棄（零殘留）＋記下關閉意願（見
-- previewOff：綁當下角色，換角色才失效），不改任何 NavRoute 選項、不碰活動
-- 路線。開＝清掉關閉意願並立刻建狀態（單站行程唯一的開啟途徑）。
-- 回 true＝已套用；false＝壞槽位。
Core.navSetPreview = function(pn, enabled)
    if not previewSlot(pn) then return false end
    if enabled ~= true then
        navPreview[pn] = nil
        previewOff[pn] = getSpecificPlayer(pn)
        return true
    end
    previewOff[pn] = nil
    if not navPreview[pn] then
        navPreview[pn] = { state = "idle", total = 0, done = 0, dist = 0 }
    end
    return true
end
-- UI：回 state, done, total, distance。state＝off（未開）／disabled（NavRoute
-- 選項關）／idle（無行程或路網未就緒）／pending（算到一半）／ok／noroad／failed。
-- distance 只含「已算出的段」，未全就緒時不是完整總距離——UI 以 done==total
-- 且 state=="ok" 判定可否當總長顯示。
Core.navPreviewState = function(pn)
    local pv = previewSlot(pn) and navPreview[pn] or nil
    if not pv then return "off", 0, 0, 0 end
    if pv.segs and previewStale(pn, pv) then return "pending", 0, 0, 0 end
    return pv.state or "idle", pv.done or 0, pv.total or 0, pv.dist or 0
end
Core.navKickAvailable = navKickAvailable
-- test:nav-preview:end

-- 未來段：先畫（活動青線隨後蓋上）。遵守 NavRoute 選項（呼叫端已查）、共用
-- drawRoutePolyline 的視窗剔除／抽樣／clip。approach 只是手動直線指引，
-- 不因此要求道路可達；整段無路者就只有那條直線。
-- test:nav-preview-draw:start（scripts/test_itinerary_routes.lua 抽本區段；
-- drawRoutePolyline／drawApproach 由該測試換成記錄樁，驗兩個表面同一份結果）
local function drawPreview(inner, mapAPI, pn)
    local pv = navPreview[pn]
    if not (pv and pv.segs) then return end
    if previewStale(pn, pv) then return end -- 編輯後的空窗不畫上一版的線
    -- 目前段只由活動線／手動指引畫，避免走過的路與舊改道以預覽殘留。
    local first = Core.navGetTarget(pn) and 2 or 1
    for i = first, pv.done do
        local seg = pv.segs[i]
        local route = seg.route
        if route then
            drawRoutePolyline(inner, route, mapAPI, 1, route.sx, route.sy,
                PREVIEW_UNDER, PREVIEW_OVER)
            drawApproach(inner, mapAPI, seg.ax, seg.ay, route.sx, route.sy, PREVIEW_OVER)
            drawApproach(inner, mapAPI, route.ex, route.ey, seg.bx, seg.by, PREVIEW_OVER)
        else
            drawApproach(inner, mapAPI, seg.ax, seg.ay, seg.bx, seg.by, PREVIEW_OVER)
        end
    end
end
-- test:nav-preview-draw:end

-- test:nav-route-draw:start（scripts/test_itinerary_routes.lua 抽本區段驗 own 旗標）
-- 主入口（主檔 drawNavTargets 開頭呼叫＝畫在旗標/箭頭之下；inner＝小地圖 inner
-- 或 ISWorldMap，共用 mapAPI/width/height/playerNum——相容論證同主檔 nav 一節）。
-- own＝自己的行程（預覽＋活動路線）可畫；false＝功能閘門 nav 擋下，只畫分享路線
-- （分享另經 navGetShared 判 share）。nil 視同 true。「顯示在」這張地圖的格（NavRoute／
-- WMNavRoute）關＝這張地圖不畫路線，也不在這張地圖觸發建圖
local function drawNavRoute(inner, own)
    local surface = inner == ISWorldMap_instance and "world" or "mini"
    if not Core.layerOn("navRoute", surface) then return end
    local pn = inner.playerNum or 0
    local playerObj = getSpecificPlayer(pn)
    if not playerObj then return end
    local px, py = playerObj:getX(), playerObj:getY()
    local weight = approachWeightFor(playerObj)
    local mapAPI = inner.mapAPI
    -- 未來段先畫：分享線與活動青線隨後蓋上。放在 target 早退之前——draft／
    -- waiting／paused 沒有活動目標，但剩餘行程照樣要看得見
    if own ~= false then drawPreview(inner, mapAPI, pn) end
    local target = Core.navGetTarget and Core.navGetTarget(pn) or nil
    -- 陣營分享目標的路線（接收方本地各自算路，零網路增量；沙盒閘門在
    -- navGetShared 內；「顯示在」這張地圖的分享格關＝不畫，同 _Nav 分享旗）。key 掃除看資料
    -- 不看顯示：桶裡消失的作者，其殘留 route 一併清；只是這張地圖不畫的不清，換到另一張地圖不重算
    local bucket = Core.navGetShared and Core.navGetShared(pn) or nil
    local prefix = pn .. ":"
    for k in pairs(navRoutes) do
        if type(k) == "string" and k:sub(1, #prefix) == prefix then
            local author = k:sub(#prefix + 1)
            if not (bucket and bucket[author]) then navRoutes[k] = nil end
        end
    end
    for k in pairs(navQueries) do -- 背景還在算的也丟（第一次算時沒有舊快取可比，算完會寫回已撤回的分享）
        if type(k) == "string" and k:sub(1, #prefix) == prefix and not (bucket and bucket[k:sub(#prefix + 1)]) then
            navQueries[k] = nil
        end
    end
    local shared = Core.layerOn("shared", surface) and bucket or nil
    if shared then
        if engine.state == "idle" then kickEngine(inner) end
        for author, st in pairs(shared) do
            drawOneRoute(inner, mapAPI, prefix .. author, st, px, py, weight,
                SHARED_UNDER, sharedOverStyle(author))
        end
    end
    if own == false then return end
    if not target then
        if navRoutes[pn] then clearRoute(pn) end
        return
    end
    -- approach（車停在道路端點、離站點還有一段越野）：契約 6.3／6.6 明令不再
    -- 尋路——只畫玩家→站點的手動直線指引，不進 ensureRoute（不重算、不重試、
    -- 不再因無路重複回報）。上一段行駛用的快取留著不動，換目標時自然收斂。
    local phase = Core.navItineraryState and Core.navItineraryState(pn)
    phase = phase and phase.phase
    if phase == "approach" then
        drawApproach(inner, mapAPI, px, py, target.x, target.y)
        return
    end
    if engine.state == "idle" then kickEngine(inner) end
    drawOneRoute(inner, mapAPI, pn, target, px, py, weight)
end
-- test:nav-route-draw:end

Core.drawNavRoute = drawNavRoute
-- _Search.lua：街名索引（ready 前回 nil＝搜尋端顯示載入中）＋引擎冷啟動
-- （搜尋可能發生在玩家從未設過導航目標時）
Core.navStreetIndex = function()
    -- streetIndex 於 extract 完成即建——building 期 graph 還在算但索引已可搜
    -- （review：等 ready 白白多顯示 1-3 秒載入中）；failed＝extract 失敗時本欄
    -- 必 nil、extract 成功後 build 失敗索引仍有效，天然安全
    return engine.streetIndex, engine.searchState
end
Core.navKickEngine = function(inner)
    if engine.state == "idle" then kickEngine(inner) end
    return engine.state
end
-- _Search.lua：唯讀狀態（refresh cache key＋pending 判定）。"nodata"＝idle 但上次
-- 探測到的容器是空的——搜尋端要顯示「無結果」而非永久「載入中」（claude/codex
-- review：retry 語意讓 idle 不再是「還在來的路上」）
Core.navEngineState = function()
    return engine.nodata and "nodata" or engine.state
end
-- 自訂道路（Roads.lua 存檔、刪除、停用、收到分享時呼叫）：版本 +1，防抖後在背景重建（customTick）。
Core.navCustomRoadsChanged = function()
    engine.customRev = engine.customRev + 1
    engine.rebuildAt = getTimestampMs() + REBUILD_DELAY_MS
end
-- UI 分辨「路網還沒好」："building"＝抽取／建圖中，或剛改的路還沒併進服務中的路網（舊圖照常導航）；
-- 最近一次重建失敗時是 "ready"（舊圖）。nodata 與未啟動都是 "idle"。
Core.navGraphState = function()
    local state = engine.state
    if state == "extracting" or state == "building" then return "building" end
    if state == "ready" then
        if engine.pending or (engine.baseStreets and engine.attemptRev ~= engine.customRev) then
            return "building"
        end
        return "ready"
    end
    return state == "failed" and "failed" or "idle"
end
-- 路網上離 (x, y) 最近、pn 看得到的一點：{ x=, y=, dist=, name=, custom= }；路網沒好、超過 maxDist
-- 或參數不合回 nil（畫線吸附、存檔「接上」、找不到道路時決定畫線起點）。skipRoadId（可省）＝
-- 編輯中的那條自己的路的 id：跳過它的舊版本（Core.roadsActive 的 ownerPn／roadId）。
Core.navNearestRoad = function(pn, x, y, maxDist, skipRoadId)
    if engine.state ~= "ready" or not engine.graph or PN_BIT[pn] == nil
        or type(x) ~= "number" or type(y) ~= "number" or type(maxDist) ~= "number"
        or x ~= x or y ~= y or x == math.huge or x == -math.huge or y == math.huge or y == -math.huge
        or not (maxDist > 0) or maxDist == math.huge
    then
        return nil
    end
    local ok, hit = pcall(NavCore.nearestRoad, engine.graph, pn, x, y, maxDist, skipRoadId)
    return ok and hit or nil
end
Core.NavRouteCore = NavCore -- 除錯/測試面（離線測試另行抽取原始碼區段）

-- Addon 公開查詢面（nav API v4；首個消費者＝MinidoracatAutoDriveFor42，見
-- docs/plan-autodrive-addon.md M1）。回傳的 route／graph 皆為唯讀本體、不複製；
-- 不寫導航目標、不另建路網。requestRoute 會刻意讀寫主線共用的
-- navRoutes[playerNum] cache（更新進度、必要時 A* 重算），只用來取得玩家目前
-- 導航目標的路線；不得拿它做 speculative／多目標查詢，否則會與 UI 路線交替
-- 覆蓋同一 cache。設目標仍只走 Core.navSetTarget——含 addon 閘門與 modData
-- 持久化的唯一入口。getNavGraph 才是純查詢，回 graph 本體＋唯讀契約，避免每次
-- 複製 ~4k 節點的 SoA 扁平陣列；尾端另回 patchState／searchState。
-- 回 (route, state)：
--   route 保留 v1-v3 { pts,len,sx,sy,ex,ey,tx,ty }；v4 additive 加：
--   segSurface/segWidth（長度恰 #pts/2-1）、數值 cost／avoidPenalty、
--   approachSurface="unknown"、patchState="applied"|"raw"、snapDist。len/cost 均不含
--   兩端 approach，cost 不含 avoidPenalty；raw 表示未套 RoadPatch、仍以原始 streets 導航。
--   segCustom（自訂道路）＝{ [段號]=true }，只標走在玩家自訂道路上的段（和官方街道重疊的段算官方）。
--   自訂道路重建換圖時所有路線快取作廢（customTick），同目標下一次 requestRoute 回新表。
--   snapDist＝玩家當下座標到 pts[1]（起點 snap 投影點）的直線距離，即出發前必須
--   越野走完的接線長度；每次 requestRoute 都刷新（沿用快取時亦然），是路線可用性
--   的單一判準。ensureRoute 的偏航閾值同步收到 DEVIATION_DIST=12，正常情況下
--   snapDist 不會超過一個路幅。
--   state＝"ok"｜"noroad"｜"badargs"｜"noplayer"｜engine 狀態（idle／extracting／
--          building／failed）——皆穩定字串，addon 可直接分支。
-- badargs 從嚴（review 指認）：playerNum 須是 0-3 整數（非整數／越界會讓
-- getSpecificPlayer 拿錯槽／回 nil，錯得無聲）；targetX/Y 須是有限數——NaN／
-- ±Infinity 進 A* 後所有距離比較恆為 false，會白跑完整張路網才回 nil。
-- test:nav-api:start（scripts/test_nav_api.lua 抽本區段跑查詢面回歸測試）
local apiTarget = { x = 0, y = 0 } -- 餵 ensureRoute 的重用暫存（它只讀 x/y、不留參考）
local function apiSlot(playerNum)
    return type(playerNum) == "number" and playerNum == playerNum
        and playerNum >= 0 and playerNum <= 3 and playerNum % 1 == 0
end
-- 有限數座標（NaN 自比不等先擋；±Infinity 由範圍比較擋）。
local function apiFinite(x, y)
    return type(x) == "number" and type(y) == "number" and x == x and y == y
        and x ~= math.huge and x ~= -math.huge and y ~= math.huge and y ~= -math.huge
end
-- 槽位／目標驗證＋玩家與 engine 就緒（requestRoute、requestDetour 與 v13 的 *From 共用）。
-- engine idle 不在此冷啟動：kickEngine 需要 mapAPI 的 streets 容器，查詢面沒有繪製表面；
-- 主線設目標的首個繪製幀會啟動（requestRouteFrom 另外自己泵，見下）。
local function apiPlayer(playerNum, targetX, targetY)
    if not apiSlot(playerNum) or not apiFinite(targetX, targetY) then
        return nil, "badargs"
    end
    local playerObj = getSpecificPlayer(playerNum)
    if not playerObj then return nil, "noplayer" end
    if engine.state ~= "ready" then return nil, engine.state end
    return playerObj
end
MinidoracatMiniMapAPI.requestRoute = function(playerNum, targetX, targetY)
    local playerObj, argState = apiPlayer(playerNum, targetX, targetY)
    if not playerObj then return nil, argState end
    apiTarget.x, apiTarget.y = targetX, targetY
    -- 查詢面本身是非繪製呼叫（AutoDrive 的控制迴圈），確定無路可以直接通知行程
    local route, routeState = ensureRoute(playerNum, apiTarget,
        playerObj:getX(), playerObj:getY(), approachWeightFor(playerObj), true, nil)
    if routeState or engine.state ~= "ready" then
        return route, routeState or engine.state
    end
    local rs = navRoutes[playerNum]
    return route, rs and rs.state or "noroad"
end
-- v13：從指定起點算路（消費者＝AutoDrive 的召喚：車從 (fromX,fromY) 開到 (toX,toY)）。
-- 快取在獨立的 navRoutes["from:"..playerNum]：navRoutes[playerNum] 會畫藍線、判行程到站，召喚不能寫進去。
-- 這一格不畫、不通知行程（navLegResult 只認數字 key）、分享清理不掃（只掃 pn..":" 開頭）、clearRoute(pn) 不清
-- （玩家換自己的導航目標不打斷召喚）；換路網、換世界時和其他快取一起清。
-- 偏航重算、snapDist、冷卻規則同 requestRoute，只是以起點座標量；approach 權重固定 12（車）；自訂道路照 playerNum 的遮罩。
-- 引擎 idle 時先泵一次 navKickAvailable：召喚時玩家多半沒有導航目標，沒有別人會啟動它。
-- 回 (route, state)：形狀（含 snapDist）與 state 字彙同 requestRoute；fromX/fromY 不是有限數＝badargs。
MinidoracatMiniMapAPI.requestRouteFrom = function(playerNum, fromX, fromY, toX, toY)
    if not apiFinite(fromX, fromY) then return nil, "badargs" end
    local playerObj, argState = apiPlayer(playerNum, toX, toY)
    if argState == "idle" then argState = navKickAvailable(playerNum) end -- 泵完只會是 idle／extracting／failed
    if not playerObj then return nil, argState end
    local key = "from:" .. playerNum
    apiTarget.x, apiTarget.y = toX, toY
    local route, routeState = ensureRoute(key, apiTarget, fromX, fromY, 12, nil, playerNum)
    if routeState or engine.state ~= "ready" then
        return route, routeState or engine.state
    end
    local rs = navRoutes[key]
    return route, rs and rs.state or "noroad"
end
-- 繞開堵點重算（nav API v3；消費者＝AutoDrive addon 的 blocked 改道）。語意同
-- requestRoute，多三個避讓參數：路徑經過 (avoidX,avoidY) 半徑 avoidR 內的路網
-- 邊吃 AVOID_PENALTY 軟封鎖（仍可達：目標貼堵點時照樣給路，有替代就繞）。
-- 成功時**覆寫**該玩家的路線快取——minimap 與後續 requestRoute 沿用 detour 線；
-- target 未變、ensureRoute 不會立刻重算蓋回（偏航／冷卻規則照舊）。v11 第 9 參見下。
-- 回 (route, state)：state 字彙同 requestRoute。
-- v9：第 7 參 moreAvoid（可省）＝更多避讓圈的扁平表 { x1, y1, r1, x2, y2, r2, … }，最多 8 圈；同一次查詢裡
-- 每圈與主圈同樣軟封鎖（路線穿任一圈 avoidPenalty>0）。AutoDrive 用它避開同一趟先前改道時已判死的堵點
-- （只避新堵點時 A* 會原路繞回舊堵點）。每圈同主圈驗參（有限數字、r>0），長度不是 3 的倍數、超過 8 圈或
-- 任一值不合＝badargs；舊消費者不傳＝行為與 v8 相同。
-- v10：第 8 參 maxSnap（可省）＝起點候選離玩家的投影距離上限（米，有限正數；不合＝badargs）：超過的候選不參賽
-- （findRouteInner），最近的候選也超過時不剪，與不傳相同（消費者看 snapDist 拒收）。不傳＝行為與 v9 相同。
-- v11：第 9 參 deferCommit（可省；給了須是 boolean）＝true 時算出的線不寫快取，只記成該玩家待接受的改道；
-- 消費者驗收通過才 commitDetour 寫進快取（小地圖藍線與後續 requestRoute 才換線），拒收就不呼叫、藍線維持原線。
-- 不傳／false＝v10 行為（算出即覆寫）：舊 AutoDrive 收下改道後靠下一次 requestRoute 從快取拿回那條線 cutover，
-- 一律不寫會讓它收下卻永遠換不了線（兩包在 Workshop 各自更新）。每次進到尋路都先清掉該玩家先前待接受的改道。
-- v13：requestDetour 與 requestDetourFrom 共用。key＝快取格（playerNum 或 "from:"..playerNum）；
-- fromX＝nil 時起點是玩家、權重照玩家在不在車上，否則起點是 (fromX,fromY)、權重固定 12。
-- v14：第 13 參 allowPending（requestDetour 第 10 參、requestDetourFrom 第 11 參；可省，給了須是 boolean）＝true 且
-- 大路網時這一幀先算 QUERY_SYNC_WORK，沒算完記成 navDetours[key] 的待算改道、回 (nil, "building")，queryTick 推進；
-- 消費者用完全相同的參數（含 moreAvoid 內容、maxSnap、deferCommit；起點權重也要相同）再呼叫：沒算完照回 building，
-- 算完照下面同步路徑交付（起點是開查詢當下的位置、標 relocate）。參數不同或換了圖＝丟掉重算。
local function detourCore(playerNum, key, fromX, fromY, targetX, targetY, avoidX, avoidY, avoidR, moreAvoid, maxSnap,
    deferCommit, allowPending)
    if type(avoidR) ~= "number" or not apiFinite(avoidX, avoidY)
        or avoidR ~= avoidR or avoidR <= 0 or avoidR == math.huge
    then
        return nil, "badargs"
    end
    if moreAvoid ~= nil then
        if type(moreAvoid) ~= "table" or #moreAvoid % 3 ~= 0 or #moreAvoid > 24 then return nil, "badargs" end
        for i = 1, #moreAvoid do
            local v = moreAvoid[i]
            if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge
                or (i % 3 == 0 and v <= 0)
            then
                return nil, "badargs"
            end
        end
    end
    if maxSnap ~= nil and (type(maxSnap) ~= "number" or not (maxSnap > 0) or maxSnap == math.huge) then
        return nil, "badargs"
    end
    if deferCommit ~= nil and type(deferCommit) ~= "boolean" then return nil, "badargs" end
    if allowPending ~= nil and type(allowPending) ~= "boolean" then return nil, "badargs" end
    local playerObj, argState = apiPlayer(playerNum, targetX, targetY)
    if not playerObj then return nil, argState end
    local pd = navDetours[key]
    navDetours[key] = nil
    local px, py, weight = fromX, fromY, 12
    if px == nil then
        px, py, weight = playerObj:getX(), playerObj:getY(), approachWeightFor(playerObj)
    end
    local g = engine.graph
    local route, aerr, relocate
    if allowPending and g.nodeCount >= LARGE_GRAPH_NODES then
        local defer = deferCommit == true
        local nMore = moreAvoid and #moreAvoid or 0
        local same = pd and pd.q and pd.q.g == g and pd.weight == weight and pd.fromX == fromX and pd.fromY == fromY
            and pd.tx == targetX and pd.ty == targetY and pd.ax == avoidX and pd.ay == avoidY and pd.ar == avoidR
            and pd.maxSnap == maxSnap and pd.defer == defer and #pd.more == nMore
        if same then
            for i = 1, nMore do
                if pd.more[i] ~= moreAvoid[i] then
                    same = false
                    break
                end
            end
        end
        local q
        if same then
            q, px, py, relocate = pd.q, pd.px, pd.py, true
            if not q.done then
                navDetours[key] = pd
                return nil, "building"
            end
        else
            q = NavCore.routeQuery(g, px, py, targetX, targetY, avoidX, avoidY, avoidR, weight, moreAvoid, maxSnap,
                playerNum)
            if not NavCore.queryRun(q, QUERY_SYNC_WORK) then
                local more = {} -- 複製：消費者可能就地改同一張表
                for i = 1, nMore do more[i] = moreAvoid[i] end
                navDetours[key] = { q = q, px = px, py = py, weight = weight, fromX = fromX, fromY = fromY,
                    tx = targetX, ty = targetY, ax = avoidX, ay = avoidY, ar = avoidR, more = more,
                    maxSnap = maxSnap, defer = defer }
                return nil, "building"
            end
        end
        route, aerr = q.route, q.err
    else
        route, aerr = NavCore.findRoute(g, px, py, targetX, targetY,
            avoidX, avoidY, avoidR, weight, moreAvoid, maxSnap, playerNum)
    end
    if aerr then logf("queryerr", "route search error; treated as no route: " .. tostring(aerr)) end
    if route then route.patchState = engine.patchState end
    if not route then return nil, "noroad" end
    local entry = { state = "ok", route = route, tx = targetX, ty = targetY,
        progressIdx = 1, progX = route.sx, progY = route.sy,
        lastBuildMs = getTimestampMs(), buildX = px, buildY = py, approachWeight = weight, relocate = relocate }
    if deferCommit then
        navDetours[key] = { entry = entry, base = navRoutes[key] }
    else
        navRoutes[key] = entry
    end
    return route, "ok"
end
MinidoracatMiniMapAPI.requestDetour = function(playerNum, targetX, targetY, avoidX, avoidY, avoidR, moreAvoid, maxSnap,
    deferCommit, allowPending)
    return detourCore(playerNum, playerNum, nil, nil, targetX, targetY, avoidX, avoidY, avoidR, moreAvoid, maxSnap,
        deferCommit, allowPending)
end
-- v13：從指定起點繞開堵點重算，寫 requestRouteFrom 那一格（"from:"..playerNum）。避讓參數與驗參同 requestDetour；
-- 一律 deferCommit：消費者驗收通過才 commitDetour（它也會找這一格）。v14：第 11 參 allowPending 同 requestDetour。
MinidoracatMiniMapAPI.requestDetourFrom = function(playerNum, fromX, fromY, toX, toY, avoidX, avoidY, avoidR, moreAvoid,
    maxSnap, allowPending)
    if not apiSlot(playerNum) or not apiFinite(fromX, fromY) then return nil, "badargs" end
    return detourCore(playerNum, "from:" .. playerNum, fromX, fromY, toX, toY, avoidX, avoidY, avoidR, moreAvoid, maxSnap,
        true, allowPending)
end
-- v11：把 requestDetour(…, deferCommit=true) 回傳、消費者驗收通過的那條線寫進路線快取（寫法同 v10 的覆寫）。
-- 回 (true, "ok")｜(false, "badargs")｜(false, "stale")。只收該玩家最近一次待接受的那個 table（identity），且快取
-- 從算的當下到現在沒換過（偏航重算、換目標或清快取、換世界都會換掉或清掉 navRoutes[pn]）、引擎仍 ready；
-- 否則 stale、不寫。快取已經是這條＝(true, "ok")（重複 commit 冪等）。不收 addon 自組的表：繪製與到站終錨都讀快取。
-- v13：這條不在玩家那一格（快取與待接受都不是它）時，改到 "from:"..playerNum 那一格找（requestDetourFrom 的改道）。
-- v14：分幀中的改道（沒有 entry）不收：消費者還沒拿到那條線。
MinidoracatMiniMapAPI.commitDetour = function(playerNum, route)
    if not apiSlot(playerNum) or type(route) ~= "table" then return false, "badargs" end
    local key = playerNum
    local rs, pending = navRoutes[key], navDetours[key]
    if not (rs and rs.route == route) and not (pending and pending.entry and pending.entry.route == route) then
        key = "from:" .. playerNum
        rs, pending = navRoutes[key], navDetours[key]
    end
    if rs and rs.route == route then return true, "ok" end
    if not (pending and pending.entry and pending.entry.route == route) or pending.base ~= rs
        or engine.state ~= "ready"
    then
        return false, "stale"
    end
    navDetours[key] = nil
    navRoutes[key] = pending.entry
    return true, "ok"
end
MinidoracatMiniMapAPI.getNavGraph = function()
    return engine.graph, engine.state, engine.patchState, engine.searchState
end
-- test:nav-api:end
