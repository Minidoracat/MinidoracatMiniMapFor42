-- MinidoracatMiniMap_Zones.lua
-- 本檔範圍：Zone 圖層繪製——fill／lines／icons 三 pass、距離閘（distGateParams／
-- zoneWithinDist）、視窗候選快取（zcCandidates）與 provider 錯誤隔離（safeDrawZone）。
-- 資料來源＝主檔 registerZoneProvider 的 registry（Core.registeredZoneProviders，
-- 共享同一實例）；本檔只渲染，不持有 registry、不碰 API 表（zone API 仍在主檔）。
-- 載入順序假設：PZ 依字母序載入同目錄 lua，'.'(0x2E) < '_'(0x5F) → 主檔必先載入並
-- 建好 MinidoracatMiniMapCore；本檔載入期只讀取其「一次性賦值」的穩定引用。主檔的
-- 兩個 prerender wrap 經 Core.drawZonePass 呼叫時查表（本檔缺席＝依 flagKey
-- log-once 可診斷，不炸 prerender）。
-- 拆檔緣由（2026-09-03）：主檔主 chunk locvar 175 貼 Kahlua 200 上限（verify 警戒
-- 190），本段 24 個頂層 local 拆出＝主檔回到 151；段內程式碼逐位元不變，
-- 離線測試 scripts/test_zone_render.lua 改從本檔抽 test:zone-render 切片。
local Core = MinidoracatMiniMapCore
if not (Core and Core.ready) then return end

-- 主檔共用成員（皆為主檔載入期一次性賦值的穩定引用；modOptions 無 PZAPI 時為 nil，
-- 沿用原 nil 檢查。registeredZoneProviders 共享同一實例：主檔 registerZoneProvider
-- 的後續插入，本檔每幀讀到的即最新內容）
local modOptions = Core.modOptions
local getBoolOption = Core.getBoolOption
local getSliderValue = Core.getSliderValue
local displayDist = Core.displayDist
local unifiedCsvSet = Core.unifiedCsvSet
local deriveAffine = Core.deriveAffine
local registeredZoneProviders = Core.registeredZoneProviders
local hasExternalZoneProvider = Core.hasExternalZoneProvider
local visibleWorldAABB = Core.visibleWorldAABB
local drawClippedEdge = Core.drawClippedEdge
local mapTextZoom = Core.mapTextZoom
local drawMapText = Core.drawMapText
local function log(msg) print("[MinidoracatMiniMap] " .. tostring(msg)) end

-- 圖標名稱提示的指標位置（元件座標），沒有就回 nil。世界地圖照原版街名 hover 的規則
-- （ISWorldMap.lua:668-674 pickMouseOverStreet）：手把玩家用畫面中央準星、滑鼠壓在子元件
-- （按鈕列、符號面板、圖例）上不算；isMouseOver 對頂層元件已排除蓋在上面的其他視窗
-- （UIElement.java:2107-2121）。小地圖只看滑鼠，穿透模式不提示（滑鼠是拿來玩遊戲的）
local function iconPointer(inner)
    if inner == ISWorldMap_instance then
        local pn = inner.playerNum
        if pn and (pn ~= 0 or (JoypadState.players[pn + 1] ~= nil
                and not wasMouseActiveMoreRecentlyThanJoypad())) then
            return inner.width / 2, inner.height / 2
        end
        if not inner:isMouseOver() or inner:isMouseOverChild() then return nil end
        return inner:getMouseX(), inner:getMouseY()
    end
    if not inner:isMouseOver() then return nil end
    if Core.isGhost and Core.isGhost() then return nil end
    return inner:getMouseX(), inner:getMouseY()
end

--------------------------------------------------------------------------------
-- Zone 圖層（資料由 registerZoneProvider 的 addon 提供；本 MOD 只渲染）：
-- 分兩段插入以對齊 z-order——fillPass 走最底層（base map 之上、框線之下），
-- linePass（框線＋名稱）與 drawMapBounds 同層。無 provider 或全空表＝dormant 零成本。
-- 閘門 per-provider：外部 addon provider 受 ZoneLayer 總開關（關則跳過該 provider、
-- 不呼叫）＋自訂區域顯示距離閘（ZoneDisplayDistance）；內部 provider（internal，
-- 如內建 POI）不受 ZoneLayer 連坐，由自家開關控制＋受 POI 顯示距離閘
-- （PoiDisplayDistance）。兩類距離閘同經 distGateParams/zoneWithinDist 合成。
--------------------------------------------------------------------------------

-- 填色：每 rect 四角 worldToUIX/Y 投影（等軸測下矩形成菱形）→ 投影後 AABB 出視窗即略過
-- （DrawPolygon 不裁切、不查 isVisible，角落小地圖會畫出視窗外，研究 §1）→ drawPolygon
-- 純色填（⚠ 參數序 r,g,b,a）。整段包 setStencilRect/clearStencilRect 硬裁到元件矩形，
-- 兜住投影誤差與貼齊視窗邊的溢出（真 GPU stencil，ISUIElement.lua:459/475）。
-- test:zone-render:start
-- Zone provider 繪製錯誤 log-once：provider 是外部 addon，個別隔離後壞的不得拖垮整個
-- pass；依 owner 各記一次（沿用動物圖標 log-once 策略），旗標存 inner 實例
local function zoneProviderErrorOnce(inner, owner, err)
    local logged = inner._minidoracatZoneProviderErr
    if not logged then
        logged = {}
        inner._minidoracatZoneProviderErr = logged
    end
    if not logged[owner] then
        logged[owner] = true
        log("Zone provider draw failed (" .. tostring(owner) .. "): " .. tostring(err))
    end
end

-- 繪製本體拆出：drawZoneFill 用 pcall(具名函式) 包起免每幀配置閉包；stencil 開啟狀態
-- 記在 inner 實例，跨 pcall 邊界回傳給呼叫端做無條件清除（見 drawZoneFill 的 A1 保護）
-- 區塊縮放 LOD 檔位（px/世界格，mapAPI:getWorldScale()；原版標記同機制
-- WorldMapGridSquareMarker.java:45）：帶 lodRect 的 zone（POI）在
-- < HIDE 整區塊不畫（此縮放下區塊已是色點，只留圖標）、< DETAIL 畫聯集框
-- （一棟一框，2~3px/格下與逐房間視覺無異、成本 1/3）、>= DETAIL 逐房間
-- 平面圖＋名稱。無 lodRect 的 zone 不參與、任何縮放照畫（Zones addon 自
-- 0.2.x 起對建物尺度區域〔聯集最長邊 ≤100 格〕自動附 lodRect 進 LOD，
-- 大範圍區域仍不附、維持全縮放可見——見其 attachLodRect；內建 POI 自
-- 0.14.1 起同判準豁免大型地標——見 MinidoracatMiniMapPOI.lua 的
-- POI_LOD_MAX_EDGE，177 格的地堡拉遠變色點前就被藏掉是誤傷）。
local ZONE_LOD_HIDE = 1.5
local ZONE_LOD_DETAIL = 6
-- 區塊底襯外擴量（螢幕 px；/scale 換算世界格後走同一仿射投影）：haloAlpha zone
-- 於細節檔在每 rect 填色下方先畫外擴此值的暗色 quad——無框線的區塊靠這圈暗色
-- 描邊與地圖及相鄰區塊分界。以螢幕 px 定義使縮放下描邊視覺粗細恆定
local ZONE_HALO_PX = 2
local lodSingle = {} -- 中距離檔重用的單元素 rect 清單（避免每 zone 每幀配置）
-- 圖標去重疊格（generation 標記免清表）：中/遠距下 lodRect zone 的圖標在同一
-- 「圖標尺寸」螢幕格內只畫第一顆——拉遠時數百顆互疊的圖標是遠距檔最大殘餘
-- 成本（每顆 1 次 drawTextureScaled Java 呼叫），疊在同格的視覺上也不可分辨
local iconGrid = {}
local iconGridGen = 0
-- zone 名稱寬度快取（ZR-4，lines pass 用）：key＝名稱字串。renderer 自有——
-- provider 回傳表是只讀契約，不得把快取寫進去
local zoneNameWidth = {}
-- 外部 zone 類別停用清單（ZoneCategoryFilter CSV；統一視窗「自訂區域」區塊的
-- 類別勾選寫入）：只作用於外部 provider 的 zone——內部 POI 有自己的 Cat_ 篩選，
-- 且其 category 欄與伺服器自訂類別是不同命名空間。無選項/空值＝全開。
-- raw 字串比對快取（同 adotsDisabledGroups 手法），選項未變不重解析
local zoneCatCache = { raw = nil, set = nil }
local function zoneDisabledCats()
    if not modOptions then return nil end
    local opt = modOptions:getOption("ZoneCategoryFilter")
    if not opt then return nil end
    local raw = tostring(opt:getValue() or "")
    if zoneCatCache.raw ~= raw then
        zoneCatCache.raw = raw
        zoneCatCache.set = unifiedCsvSet(raw)
    end
    return zoneCatCache.set
end

-- 顯示距離閘參數（沙盒＋全域上限 AllInfoDistance＋玩家自訂滑條，經 displayDist
-- 合成取最小正值）：internal provider（內建 POI）走 PoiDisplayDistance，外部
-- addon zone（自訂區域等）走 ZoneDisplayDistance——兩者獨立啟用。語意近安全
-- 屋距離閘——zone 矩形（distRects 或 rects）最近點距玩家 N 格內才顯示；二維、
-- 不計樓層。回傳 px, py, pdist², zdist²（各自未啟用＝nil＝該類全放行）與
-- poiBlocked/zoneBlocked（該類距離啟用但缺玩家：fail closed，該類 provider
-- 整段不畫——同 drawSafehouses 的缺玩家語意）。功能閘門 poi 被擋（_FeatureGate.lua，
-- 缺檔＝放行）同樣讓 poiBlocked 為真：只關內建 POI，外部 zone 與搜尋不受影響
local function distGateParams(inner)
    local pn = inner.playerNum or 0
    local fa = Core.featureAllowed
    local poiOff = fa ~= nil and not fa(pn, "poi", inner == ISWorldMap_instance and "world" or "mini")
    local pdist = displayDist("PoiDisplayDistance", pn)
    -- zdist 僅在有外部 provider 時求值：displayDist 內含 "Client"..name 字串
    -- 配置＋選項/沙盒查找，純本體（無 zone addon）每幀 3 pass×2 表面全屬浪費
    -- （三 lane review 同報）；hasExternalZoneProvider 是 ≤2 項純 Lua 迴圈
    local zdist = hasExternalZoneProvider() and displayDist("ZoneDisplayDistance", pn) or nil
    if not pdist and not zdist then return nil, nil, nil, nil, poiOff, false end
    local playerObj = getSpecificPlayer(pn)
    if not playerObj then
        return nil, nil, nil, nil, poiOff or pdist ~= nil, zdist ~= nil
    end
    return playerObj:getX(), playerObj:getY(),
        pdist and pdist * pdist or nil, zdist and zdist * zdist or nil, poiOff, false
end

-- 玩家點到矩形最近點的距離平方；夾限用純 Lua 比較而非 math.max/min——Kahlua
-- 下庫函式是 JavaFunction，每 zone 多次跨界呼叫在預裁前發生、全圖 ~1669 筆
-- ×1~3 pass 會積成可觀成本
local function rectDist2(rc, px, py)
    local dx = px < rc.x1 and (rc.x1 - px) or (px > rc.x2 and (px - rc.x2) or 0)
    local dy = py < rc.y1 and (rc.y1 - py) or (py > rc.y2 and (py - rc.y2) or 0)
    return dx * dx + dy * dy
end

-- zone 是否落在距離內：逐矩形判距，任一矩形最近點在 N 格內即顯示。量測對象
-- ＝distRects（有有效元素時）否則 rects——POI 整棟外框模式畫整棟框但仍量分類
-- 房間，使該外觀開關不改變可見距離。⚠ lodRect 不是整棟建築 bbox，逐房間模式
-- 下是分類房間聯集的 AABB（大型建物的分類房間可能只佔一角，AABB 也含無房間的
-- 空白區——codex review 以實資料證明兩者可差數十格），故僅作快速排除：點到
-- AABB 的距離是點到任一內含矩形距離的下界，AABB 超距＝全部超距，免逐矩形。
-- 快排的適用面（lodCovers＝呼叫端傳 provider.internal）：
--   · rects 路徑恆可快排——lodRect 契約保證涵蓋 rects；
--   · distRects 路徑僅 internal 快排——POI 建構保證 distRects ⊆ lodRect
--     （整棟模式 distRects＝原房間矩形、lodRect 由整棟框算出；且該模式
--     distRects 可達一棟 200+ 房間，無快排時超距 zone 無法提早跳出，會回退
--     0.16.0 壓掉的 1669-zone 鬆判熱點——claude lane review）；外部 addon 的
--     distRects 契約不要求含於 lodRect，快排會錯誤隱藏（codex review）。
-- distRects 型別防呆（iconRect 同款標準，但更深一層——codex lane review 兩輪
-- 論證：safeDrawZone 的 pcall 不是安全降級，provider 每幀回同一壞表＝整層
-- （含 POI）每幀重滅直到資料改，滅層防護值得付跨界檢查）：
--   · 表級：distRects 非 table（欄位型別搞錯）→ 視為未提供、回退 rects；
--     type() 是 JavaFunction 跨界，nil 先短路——無 distRects 的多數 zone 不付；
--   · 元素級：非 table 元素（平陣列 {42,43} 是現實失誤形態；number 索引在
--     Kahlua 拋錯）與缺欄元素一律跳過；成本＝每有效判定元素 +1 次 type()
--     跨界，僅距離閘啟用時發生、且 internal 由 lodRect 快排先擋超距 zone；
--   · 無任何有效元素（空表／全殘缺／全非 table）＝視為未提供、回退 rects
--     路徑（codex lane review：空表原本 n==0 放行＝繞過距離閘）；有有效元素
--     但全部超距＝隱藏——絕不回退 rects，那會讓整棟框替房間解鎖可見距離。
-- rects 路徑不驗欄位：rects 是繪製用硬性欄位，殘缺本就炸 pass（既有契約面）。
-- 無矩形者放行（後續本就無物可畫）。呼叫端以該 provider 的有效距離 gd2 短路
-- （閘未啟用零成本）；fill/lines/icons 三 pass 同一判定，整 zone 一致顯隱。
local function zoneWithinDist(z, px, py, dist2, lodCovers)
    local dr = z.distRects
    if dr ~= nil and type(dr) == "table" then
        if lodCovers then
            local lod = z.lodRect
            if lod and rectDist2(lod, px, py) > dist2 then return false end
        end
        local seen = false
        for i = 1, #dr do
            local rc = dr[i]
            if type(rc) == "table" and rc.x1 and rc.y1 and rc.x2 and rc.y2 then
                seen = true
                if rectDist2(rc, px, py) <= dist2 then return true end
            end
        end
        if seen then return false end
    end
    local lod = z.lodRect
    if lod and rectDist2(lod, px, py) > dist2 then return false end
    local rects = z.rects
    local n = rects and #rects or 0
    if n == 0 then return true end
    for i = 1, n do
        if rectDist2(rects[i], px, py) <= dist2 then return true end
    end
    return false
end

-- ═══ 三 pass 共用：視窗候選快取（ZC；2026-08-19 GameProfiler Y/W 輪定位） ═══
-- 熱點不是 draw call 而是 Kahlua 每 UI 幀 3 pass × 全量 zone（POI ~1669 筆）的
-- 篩選迴圈本身（無 JIT，每迴圈體 ~µs 級；W/Y 差分：Lua 疊繪 ~6.0ms/次中
-- POI/Zone 佔 ~5.6ms）。快取「與外擴視窗相交＋通過共通閘門」的候選索引，
-- 三 pass 共用同一份；pass 專屬條件（fillAlpha/border/icon/LOD/精確距離閘）
-- 仍逐候選判定——候選是精確集的超集，繪製結果逐像素不變。
-- 失效鍵：zones 表引用（POI 重建即換表）＋ disCats 集引用＋ 距離閘參數
-- （per-provider：internal 走 PoiDisplayDistance、外部走 ZoneDisplayDistance，
-- 由呼叫端選定後經 gate2 傳入；未啟用＝nil，候選集與玩家座標無關、不因
-- 玩家移動被迫重建）＋ 玩家移動 >16 格（僅距離閘生效時）＋
-- 視窗溢出外擴框（zoom/尺寸變化必溢出）＋ TTL 1s——registerZoneProvider 契約
-- 只要求回表，允許 addon 原地增刪同一表，identity 抓不到 mutate，TTL 兜底
-- （stale 顯示上限 1s；靜態 addon 零影響）。TTL 存建構時刻而非到期時刻：
-- 時鐘回撥（now < builtMs）視為到期，與玩家座標匯出的節流慣例一致。
-- provider.fn 每幀照呼（identity 鍵需要當前表引用）；每幀回新表的 addon 自然
-- 退化為每幀重建——即原全量掃描成本，外加每 zone 一次 zcZoneBBox 呼叫與
-- list 寫入（對該類 provider 是淨增；addon 回報 0.16.0 後變慢先查此），不錯繪。
-- 兩層候選（2026-10-07 DevProfiler：預設縮放下 ±ZC_PAD 外擴框比視窗大一個數量級，
-- 三 pass 每幀大多在空掃窗外的候選）：大候選＝全量掃描結果（外擴 ZC_PAD，重建頻率不變）；
-- 近候選＝大候選裡與「視窗 ±ZC_NEAR_PAD」相交者，只掃大候選、保持原順序，三 pass 逐幀走它。
-- 兩層的超集論證相同（containment 框＋halo 餘裕），繪製呼叫序列逐筆不變。
local ZC_PAD = 64      -- 大候選外擴（世界格）：站立零重建，移動每 ~PAD/4 格一次
local ZC_NEAR_PAD = 16 -- 近候選外擴（世界格）：移動每 ~16 格從大候選重篩一次
local ZC_TTL_MS = 1000
local ZC_MOVE2 = 256   -- 距離閘生效時玩家移動平方閾值（16 格）

-- zone 可繪幾何的聯集 AABB：lodRect 或逐 rects，再併 iconRect——
-- lodRect 是 provider API 契約要求的 rects 涵蓋框（registerZoneProvider 文檔；
-- 內部 POI provider 由建構保證）：不合規（過小）的 lodRect 先前只影響 LOD
-- 檔位，本快取讓 detail zoom 也依它裁候選（信任契約與 lodSingle 一致）。
-- iconRect 是「rects 外」的合法圖標錨點（icons pass 契約：四欄齊備才採用），
-- 不併會讓「框在 A、圖標釘在 B」的合法 zone 被候選整個裁掉（codex/grok review）
local function zcZoneBBox(z)
    local x1, y1, x2, y2
    local lod = z.lodRect
    if lod then
        x1, y1, x2, y2 = lod.x1, lod.y1, lod.x2, lod.y2
    else
        local rects = z.rects
        local n = rects and #rects or 0
        if n > 0 then
            local rc = rects[1]
            x1, y1, x2, y2 = rc.x1, rc.y1, rc.x2, rc.y2
            for i = 2, n do
                rc = rects[i]
                if rc.x1 < x1 then x1 = rc.x1 end
                if rc.y1 < y1 then y1 = rc.y1 end
                if rc.x2 > x2 then x2 = rc.x2 end
                if rc.y2 > y2 then y2 = rc.y2 end
            end
        end
    end
    local ir = z.iconRect
    if ir and ir.x1 and ir.y1 and ir.x2 and ir.y2 then
        if x1 == nil then
            x1, y1, x2, y2 = ir.x1, ir.y1, ir.x2, ir.y2
        else
            if ir.x1 < x1 then x1 = ir.x1 end
            if ir.y1 < y1 then y1 = ir.y1 end
            if ir.x2 > x2 then x2 = ir.x2 end
            if ir.y2 > y2 then y2 = ir.y2 end
        end
    end
    return x1, y1, x2, y2
end

-- 消費端 stale-index sentinel：TTL 內同表被原地移除元素時 zones[cand[ci]] 為
-- nil——回這張凍結空表讓 pass 的既有條件（z.fill/z.border/z.icon 全 nil）自然
-- 跳過，不得拋錯——否則 safeDrawZone 中止＝整層圖層當幀消失（codex review）
local ZC_EMPTY = {}

-- 近候選：大候選（e.list，bbox 存在 e.bx1..e.by2）裡與「視窗 ±ZC_NEAR_PAD」相交者，順序不變。
-- 失效鍵＝大候選版本 e.ver＋近 containment 框；篩選框同樣多留 halo 餘裕（理由同大候選）。
-- 內部 provider（內建 POI：原子換表、不原地改，identity 鍵即足以失效）另建衍生清單，
-- 讓遠距縮放不必每幀掃過畫不出東西的候選（2026-09-30 E2E fps-sp，非 debug、389×380 小地圖、
-- zoom 12 整張地圖入鏡 1319-1669 候選：fill 1.1-1.3ms、lines 1.0-1.1ms 幾乎全空掃，icons 3.4-4.0ms）：
--   noLod：無 lodRect 的候選（地標）。lodRect zone 在 fill（scale<HIDE）與 lines（scale<DETAIL；
--     內部無 nameFar）的逐 zone 條件恆不成立，只掃 noLod＝同樣的繪製、同樣的順序；
--   圖標平行陣列：iconOnce zone 的錨點中心與 lod 旗標。icons pass 逐候選的表查找、iconRect 判斷
--     與中心計算改在這裡做一次，繪製公式不變＝逐位元相同。有非 iconOnce 的圖標 zone 就不走（icFast）。
-- 外部 addon 允許原地改表（TTL 兜底），各 pass 仍逐幀照讀，不用衍生清單
local function zcNear(e, internal, zones, vMinX, vMaxX, vMinY, vMaxY)
    if e.nearVer == e.ver and vMinX >= e.nqMinX and vMaxX <= e.nqMaxX
        and vMinY >= e.nqMinY and vMaxY <= e.nqMaxY then
        return e.near, e
    end
    e.nearVer = e.ver
    e.nqMinX, e.nqMaxX = vMinX - ZC_NEAR_PAD, vMaxX + ZC_NEAR_PAD
    e.nqMinY, e.nqMaxY = vMinY - ZC_NEAR_PAD, vMaxY + ZC_NEAR_PAD
    local haloPad = e.haloPad
    local bMinX, bMaxX = e.nqMinX - haloPad, e.nqMaxX + haloPad
    local bMinY, bMaxY = e.nqMinY - haloPad, e.nqMaxY + haloPad
    local near = e.near
    if near then
        for i = #near, 1, -1 do near[i] = nil end
    else
        near = {}; e.near = near
    end
    local noLod, nl, icZ, icX, icY, icLod, ni, fast
    if internal then
        noLod = e.noLod
        if noLod then
            for i = #noLod, 1, -1 do noLod[i] = nil end
        else
            noLod = {}; e.noLod = noLod
        end
        icZ, icX, icY, icLod = e.icZ or {}, e.icX or {}, e.icY or {}, e.icLod or {}
        e.icZ, e.icX, e.icY, e.icLod = icZ, icX, icY, icLod
        nl, ni, fast = 0, 0, true
    end
    local list, bx1, by1, bx2, by2 = e.list, e.bx1, e.by1, e.bx2, e.by2
    local m = 0
    for i = 1, e.n do
        local x1 = bx1[i]
        if x1 == false or (bx2[i] >= bMinX and x1 <= bMaxX and by2[i] >= bMinY and by1[i] <= bMaxY) then
            local zi = list[i]
            m = m + 1
            near[m] = zi
            local z = internal and zones[zi]
            if z then
                local lod = z.lodRect
                if lod == nil then
                    nl = nl + 1
                    noLod[nl] = zi
                end
                local icon, rects = z.icon, z.rects
                if icon and icon.tex and rects then
                    if z.iconOnce then
                        -- 錨點同 icons pass：iconRect 四欄齊備才採用，否則 rects[1]
                        local rc = rects[1]
                        local ir = z.iconRect
                        if ir and ir.x1 and ir.y1 and ir.x2 and ir.y2 then rc = ir end
                        if rc then
                            ni = ni + 1
                            icZ[ni] = zi
                            icX[ni], icY[ni] = (rc.x1 + rc.x2) / 2, (rc.y1 + rc.y2) / 2
                            icLod[ni] = lod ~= nil
                        end
                    else
                        fast = false
                    end
                end
            end
        end
    end
    if internal then e.icN, e.icFast = ni, fast end
    return near, e
end

local function zcCandidates(inner, provider, zones, disCats, scale,
                            vMinX, vMaxX, vMinY, vMaxY, ppx, ppy, gate2)
    local zc = inner._minidoracatZC
    if not zc then zc = {}; inner._minidoracatZC = zc end
    local e = zc[provider]
    local now = getTimestampMs()
    -- zones 表比較用 rawequal：外部 addon 的表帶 __eq metatable 時 `==` 會呼叫
    -- 它——誤判相等＝沿用錯候選、拋錯＝整個 pass 中止（codex review）。disCats
    -- 走 `==`（zoneDisabledCats 只回內部 cache 表或 nil，無 __eq 面）。rawequal/
    -- rawget 在 Kahlua BaseLib 有註冊——證據 scripts/tests/test_kahlua_globals.py
    -- 的 verified 白名單（勿「簡化」回 ==／[]，那正是要防的路徑）。
    -- 失效鍵：zones 表引用／disCats 集引用／距離閘參數 gate2（per-provider，
    -- 呼叫端選定：internal＝POI 距離、外部＝自訂區域距離）／scale
    -- （zoom 檔位；halo 世界尺寸依它）／TTL／containment 框／玩家移動（閘生效時）
    local hit = e and rawequal(e.zones, zones) and e.disCats == disCats and e.gate2 == gate2
        and e.scale == scale -- zoom 檔位未必伴隨視窗溢出：獨立失效鍵（A14-11 鎖）
        -- TTL 只為「外部 addon 原地 mutate」兜底；internal POI provider 一律原子換表
        -- （MinidoracatMiniMapPOI.lua buildPoiConverted：poiZones = built），identity 鍵
        -- 已足以失效，站立時不再每秒全量重建 ~1670 個 zone bbox（正式服取樣
        -- zcZoneBBox 0.22-0.25%）。時鐘回撥仍重建（now < builtMs）
        and now >= e.builtMs and (provider.internal or now - e.builtMs < ZC_TTL_MS)
        and vMinX >= e.qMinX and vMaxX <= e.qMaxX
        and vMinY >= e.qMinY and vMaxY <= e.qMaxY
    if hit and gate2 then
        local dx, dy = ppx - e.ppx, ppy - e.ppy
        hit = dx * dx + dy * dy <= ZC_MOVE2
    end
    if hit then return zcNear(e, provider.internal, zones, vMinX, vMaxX, vMinY, vMaxY) end
    if not e then
        e = { ver = 0, bx1 = {}, by1 = {}, bx2 = {}, by2 = {} }
        zc[provider] = e
    end
    e.zones = zones
    e.disCats = disCats
    e.gate2 = gate2
    e.scale = scale
    e.ppx, e.ppy = ppx, ppy
    e.builtMs = now
    -- 兩層外擴框（codex review：halo 必須留在「containment 之外」的餘裕）——
    --   containment 框（qMin/qMax）＝視窗 ±ZC_PAD：命中時允許視窗平移的上限；
    --   建構篩選框（bMin/bMax）＝視窗 ±(ZC_PAD＋halo 世界尺寸)：zone bbox 相交
    --   測試用。如此「篩選框外的 zone」距任何允許的視窗恆 > halo，其 halo
    --   繪製外擴（ZONE_HALO_PX/scale）伸不進窗——超集在平移滿 PAD 時仍成立
    local haloPad = ZONE_HALO_PX / scale
    e.haloPad = haloPad
    e.qMinX, e.qMaxX = vMinX - ZC_PAD, vMaxX + ZC_PAD
    e.qMinY, e.qMaxY = vMinY - ZC_PAD, vMaxY + ZC_PAD
    local bMinX, bMaxX = e.qMinX - haloPad, e.qMaxX + haloPad
    local bMinY, bMaxY = e.qMinY - haloPad, e.qMaxY + haloPad
    -- 距離閘鬆判上限：精確 zoneWithinDist 留在各 pass 內，這裡 +PAD+halo+16
    -- 保證「移動閾值內的任何精確通過者」都在候選中（精確判基準點與建構錨點
    -- 至多差 16 格，rect 距離差至多同值；PAD/halo 項涵蓋視窗重用餘裕）
    local loose2
    if gate2 then
        local r = math.sqrt(gate2) + ZC_PAD + haloPad + 16
        loose2 = r * r
    end
    local list = e.list
    if list then
        for i = #list, 1, -1 do list[i] = nil end
    else
        list = {}; e.list = list
    end
    -- bbox 每次現算：重建本就全清語意（TTL 兜 in-place mutate），跨呼叫 memo
    -- 是死路——留表只會每次重建配置 ~1670 個垃圾小表（claude review）。
    -- 候選的 bbox 存平行陣列（無幾何＝false，恆入近候選），近候選重篩不再回頭算
    local bx1, by1, bx2, by2 = e.bx1, e.by1, e.bx2, e.by2
    local n = 0
    for zi = 1, #zones do
        -- z 可為 nil：`zones[i]=nil` 挖洞屬違約輸入（契約 C2 要求連續陣列）。
        -- guard 只保證不拋錯（與消費端 sentinel 對稱）；`#` 對洞表未定義，
        -- 洞後項目可能不掃＝漏畫（快取前的三 pass 同此語意，非本快取引入）
        local z = zones[zi]
        if z then
            local x1, y1, x2, y2 = zcZoneBBox(z)
            if not (disCats and z.category and disCats[z.category])
                and (not loose2 or zoneWithinDist(z, ppx, ppy, loose2, provider.internal))
                and (x1 == nil or (x2 >= bMinX and x1 <= bMaxX
                    and y2 >= bMinY and y1 <= bMaxY)) then
                n = n + 1
                list[n] = zi
                bx1[n], by1[n], bx2[n], by2[n] = x1 or false, y1, x2, y2
            end
        end
    end
    e.n = n
    e.ver = e.ver + 1
    return zcNear(e, provider.internal, zones, vMinX, vMaxX, vMinY, vMaxY)
end

-- 三 pass 的逐幀共用量：縮放檔、可視框、仿射係數、距離閘參數。同一次 prerender 內視野
-- 與選項不變，主檔兩個 prerender wrap 在呼叫 pass 前遞增 inner._minidoracatFrame，同一幀的
-- 第二、三個 pass 直接沿用（2026-10-07 DevProfiler：每 pass 各算一次＝每幀 3×約 22µs）。
-- 沒有幀號（離線測試、其他呼叫端）＝每次現算，與分開算的結果相同。
-- 視野預裁（v3 後區塊模式數千矩形×8 次投影/幀會壓垮 FPS）：世界座標 AABB 不相交者直接
-- 跳過，連投影都不做——外接框是視窗超集，被裁者投影後必在窗外、原本的螢幕裁切也不會畫，
-- 逐像素不變。退化行為：uiToWorld 未就緒回 0.0F 時外接框塌縮＝三 pass 整幀全裁
-- （舊碼該情況同樣什麼都畫不出，見 icons pass 論證）
local NO_MASK = {}
local function zoneFrame(inner)
    local f = inner._minidoracatZoneFrame
    local tok = inner._minidoracatFrame
    if f and tok ~= nil and f.tok == tok then return f end
    if not f then
        f = {}
        inner._minidoracatZoneFrame = f
    end
    local mapAPI = inner.mapAPI
    f.scale = mapAPI:getWorldScale()
    local vMinX, vMaxX, vMinY, vMaxY = visibleWorldAABB(inner)
    f.vMinX, f.vMaxX, f.vMinY, f.vMaxY = vMinX, vMaxX, vMinY, vMaxY
    local acx = math.floor((vMinX + vMaxX) / 2)
    local acy = math.floor((vMinY + vMaxY) / 2)
    f.acx, f.acy = acx, acy
    f.p0x, f.p0y, f.sxx, f.sxy, f.syx, f.syy = deriveAffine(mapAPI, acx, acy)
    f.ppx, f.ppy, f.pdist2, f.zdist2, f.poiBlocked, f.zoneBlocked = distGateParams(inner)
    -- 「顯示在」這張地圖的格（Core.LAYER_MAPS）：provider.layer＝內部 provider 的圖層名（poi／parking／pumps），
    -- 外部 provider 一律是自訂區域（zones）。表重用、不每幀配置
    local on = f.layerOn
    if not on then
        on = {}
        f.layerOn = on
    end
    local surface = inner == ISWorldMap_instance and "world" or "mini"
    -- 清爽模式（_Clean.lua；只有開著的角落小地圖才有表）：四層各自暫藏，只擋這一幀畫不畫，
    -- provider 資料、候選快取與「顯示在」設定都不動；三 pass 經 providerShown 一致，資源點命中跟著消失
    local m = Core.cleanMask and Core.cleanMask(inner) or NO_MASK
    on.poi = Core.layerOn("poi", surface) and not m.poi
    on.parking = Core.layerOn("parking", surface) and not m.parking
    on.pumps = Core.layerOn("pumps", surface) and not m.pumps
    on.zones = Core.layerOn("zones", surface) and not m.zones
    f.tok = tok -- 最後才標記：中途拋錯的半套不會被同幀其他 pass 沿用
    return f
end

-- provider 這一幀能不能畫：「顯示在」這張地圖的格＋per-provider 母開關（optionKey 有給才 gate）。
-- 沒有 layer 的內部 provider（離線測試直接塞的表）只看母開關
local function providerShown(fr, provider)
    local key = provider.layer
    if key == nil and not provider.internal then key = "zones" end
    if key ~= nil and not fr.layerOn[key] then return false end
    return not provider.optionKey or getBoolOption(provider.optionKey, true)
end

local function drawZoneFillBody(inner)
    local w, h = inner.width, inner.height
    local fr = zoneFrame(inner)
    local scale = fr.scale
    local vMinX, vMaxX, vMinY, vMaxY = fr.vMinX, fr.vMaxX, fr.vMinY, fr.vMaxY
    local acx, acy = fr.acx, fr.acy
    local p0x, p0y, sxx, sxy, syx, syy = fr.p0x, fr.p0y, fr.sxx, fr.sxy, fr.syx, fr.syy
    local ppx, ppy, pdist2, zdist2, poiBlocked, zoneBlocked =
        fr.ppx, fr.ppy, fr.pdist2, fr.zdist2, fr.poiBlocked, fr.zoneBlocked
    for pi = 1, #registeredZoneProviders do
        local provider = registeredZoneProviders[pi]
        -- 閘門：「顯示在」這張地圖的格（內部 POI／停車場各自一層、外部 provider＝自訂區域）＋
        -- per-provider 母開關（optionKey 有給才 gate）——providerShown；距離閘 per-provider——internal
        -- 走 POI 距離（PoiDisplayDistance），外部走自訂區域距離（ZoneDisplayDistance），皆含
        -- 全域上限與玩家滑條（見 distGateParams；該類距離啟用但缺玩家＝fail closed
        -- 整段跳過）；任一關則 pok 留 nil、整段跳過
        local gd2, gBlocked
        if provider.internal then gd2, gBlocked = pdist2, poiBlocked
        else gd2, gBlocked = zdist2, zoneBlocked end
        local pok, zones
        if not gBlocked and providerShown(fr, provider) then
            -- A2：每個 provider 個別 pcall，壞的跳過續跑下一個（附 owner，log-once）
            pok, zones = pcall(provider.fn)
        end
        if pok == false then
            zoneProviderErrorOnce(inner, provider.owner, zones)
        -- hasFill 聚合旗標（perf 稽核 ZR-1）：false＝provider 聲明本 pass 無可畫
        -- 內容，整段跳過（預設純圖標模式下省每幀全 zone 空掃）；nil＝未聲明
        -- （外部 addon），照舊逐 zone 判斷
        elseif type(zones) == "table" and zones.hasFill ~= false then
            -- 外部 zone 類別篩選（內部 POI 走自家 Cat_，不受此清單影響）
            local disCats = not provider.internal and zoneDisabledCats() or nil
            local cand, ce = zcCandidates(inner, provider, zones, disCats, scale,
                vMinX, vMaxX, vMinY, vMaxY, ppx, ppy, gd2)
            -- 拉遠檔 lodRect zone 整區不畫（下方條件），內部 provider 只掃地標（見 zcCandidates）
            if provider.internal and scale < ZONE_LOD_HIDE then cand = ce.noLod end
            for ci = 1, #cand do
                local z = rawget(zones, cand[ci]) or ZC_EMPTY -- rawget: stale slot 不得觸發第三方 __index（codex review）
                local fill, rects = z.fill, z.rects
                local lod = z.lodRect
                -- fillAlpha==0（如 POI 圖標模式）早退，連投影都省；LOD 拉遠檔整區不畫；
                -- zone 另過該 provider 的顯示距離閘（not gd2 先行短路：閘未啟用
                -- ——絕大多數玩家的預設——不付逐 zone 函式呼叫）
                if fill and rects and z.fillAlpha ~= 0
                    and not (disCats and z.category and disCats[z.category])
                    and not (lod and scale < ZONE_LOD_HIDE)
                    and (not gd2 or zoneWithinDist(z, ppx, ppy, gd2, provider.internal)) then
                    local a = z.fillAlpha or 0.2
                    local rn = #rects
                    if lod and scale < ZONE_LOD_DETAIL then
                        lodSingle[1] = lod
                        rects, rn = lodSingle, 1
                    end
                    -- 底襯 pass（haloAlpha）：先畫全部外擴暗色 quad、再畫
                    -- 全部填色——分兩圈使同 zone 相鄰矩形（L 形建物）的內部接縫被後畫
                    -- 的填色蓋掉，暗邊只留在區塊外緣；跨 zone 的暗邊蓋在先畫的鄰棟填色
                    -- 上，正是要的分界。成本每 rect 1 次 drawPolygon（stencil 裁切、
                    -- 零 Lua 裁線），遠低於舊框線的 4 條 drawClippedEdge。
                    -- 檔位：lodRect zone 細節檔限定（城市尺度 fill 是效能熱點，中距檔
                    -- 維持純填色零新增成本）；無 lodRect 的地標/大範圍 zone 全檔位畫
                    -- ——地堡實測回饋：橄欖綠 0.2 alpha 融進迷彩地形，中距整棟剛好
                    -- 同框時沒有暗邊＝「有染色卻看不出區域」；拉近後框大於視窗、邊
                    -- 又在螢幕外。此類 zone 全圖僅 20 筆地標＋少數伺服器大區域，
                    -- 每 rect 多 1 次 drawPolygon 可忽略
                    local halo = z.haloAlpha
                    if halo and halo > 0 and (lod == nil or scale >= ZONE_LOD_DETAIL) then
                        local wpad = ZONE_HALO_PX / scale
                        for ri = 1, rn do
                            local rc = rects[ri]
                            local hx1, hy1 = rc.x1 - wpad, rc.y1 - wpad
                            local hx2, hy2 = rc.x2 + wpad, rc.y2 + wpad
                            if hx2 >= vMinX and hx1 <= vMaxX and hy2 >= vMinY and hy1 <= vMaxY then
                                local dx1, dy1 = hx1 - acx, hy1 - acy
                                local dx2, dy2 = hx2 - acx, hy2 - acy
                                local ux1, uy1 = p0x + dx1 * sxx + dy1 * syx, p0y + dx1 * sxy + dy1 * syy
                                local ux2, uy2 = p0x + dx2 * sxx + dy1 * syx, p0y + dx2 * sxy + dy1 * syy
                                local ux3, uy3 = p0x + dx2 * sxx + dy2 * syx, p0y + dx2 * sxy + dy2 * syy
                                local ux4, uy4 = p0x + dx1 * sxx + dy2 * syx, p0y + dx1 * sxy + dy2 * syy
                                -- 純 Lua min/max 比較鏈（ZR-2：math.* 在 Kahlua 是 JavaFunction
                                -- 跨界呼叫——rectDist2 既有先例；每個過預裁 rect 省 4 次跨界）
                                local minx, maxx = ux1, ux1
                                if ux2 < minx then minx = ux2 elseif ux2 > maxx then maxx = ux2 end
                                if ux3 < minx then minx = ux3 elseif ux3 > maxx then maxx = ux3 end
                                if ux4 < minx then minx = ux4 elseif ux4 > maxx then maxx = ux4 end
                                local miny, maxy = uy1, uy1
                                if uy2 < miny then miny = uy2 elseif uy2 > maxy then maxy = uy2 end
                                if uy3 < miny then miny = uy3 elseif uy3 > maxy then maxy = uy3 end
                                if uy4 < miny then miny = uy4 elseif uy4 > maxy then maxy = uy4 end
                                if maxx >= 0 and minx <= w and maxy >= 0 and miny <= h then
                                    if not inner._minidoracatZoneStencilOn then
                                        inner:setStencilRect(0, 0, w, h)
                                        inner._minidoracatZoneStencilOn = true
                                    end
                                    inner:drawPolygon(nil, ux1, uy1, ux2, uy2, ux3, uy3, ux4, uy4,
                                        0, 0, 0, halo)
                                end
                            end
                        end
                    end
                    for ri = 1, rn do
                        local rc = rects[ri]
                        if rc.x2 >= vMinX and rc.x1 <= vMaxX and rc.y2 >= vMinY and rc.y1 <= vMaxY then
                            local dx1, dy1 = rc.x1 - acx, rc.y1 - acy
                            local dx2, dy2 = rc.x2 - acx, rc.y2 - acy
                            local ux1, uy1 = p0x + dx1 * sxx + dy1 * syx, p0y + dx1 * sxy + dy1 * syy
                            local ux2, uy2 = p0x + dx2 * sxx + dy1 * syx, p0y + dx2 * sxy + dy1 * syy
                            local ux3, uy3 = p0x + dx2 * sxx + dy2 * syx, p0y + dx2 * sxy + dy2 * syy
                            local ux4, uy4 = p0x + dx1 * sxx + dy2 * syx, p0y + dx1 * sxy + dy2 * syy
                            -- 純 Lua min/max 比較鏈（ZR-2，同 halo 段註解）
                            local minx, maxx = ux1, ux1
                            if ux2 < minx then minx = ux2 elseif ux2 > maxx then maxx = ux2 end
                            if ux3 < minx then minx = ux3 elseif ux3 > maxx then maxx = ux3 end
                            if ux4 < minx then minx = ux4 elseif ux4 > maxx then maxx = ux4 end
                            local miny, maxy = uy1, uy1
                            if uy2 < miny then miny = uy2 elseif uy2 > maxy then maxy = uy2 end
                            if uy3 < miny then miny = uy3 elseif uy3 > maxy then maxy = uy3 end
                            if uy4 < miny then miny = uy4 elseif uy4 > maxy then maxy = uy4 end
                            if maxx >= 0 and minx <= w and maxy >= 0 and miny <= h then
                                if not inner._minidoracatZoneStencilOn then
                                    inner:setStencilRect(0, 0, w, h)
                                    inner._minidoracatZoneStencilOn = true
                                end
                                inner:drawPolygon(nil, ux1, uy1, ux2, uy2, ux3, uy3, ux4, uy4,
                                    fill.r, fill.g, fill.b, a)
                            end
                        end
                    end
                end
            end
        end
    end
end

local function drawZoneFill(inner)
    if #registeredZoneProviders == 0 then return end
    inner._minidoracatZoneStencilOn = false
    -- A1：繪製本體整段包 pcall，clearStencilRect 於其後無條件執行——setStencilRect 後
    -- 任何繪製/provider 錯誤都不得漏掉 clear，否則引擎全域 stencilLevel 洩漏（set 未配對
    -- clear）→ 當幀後續 UI 持續被小地圖矩形裁切
    local ok, err = pcall(drawZoneFillBody, inner)
    if inner._minidoracatZoneStencilOn then inner:clearStencilRect() end
    -- clear 已保證執行後，把繪製錯誤交回呼叫端 safeDrawZone 的 log-once（保留原行為）
    if not ok then error(err, 0) end
end

-- 區塊名稱標籤（深底白字；(x, y)＝字的左上角，tw／th＝已乘文字倍率的字寬高）：地圖與設定預覽共用
local function drawZoneName(inner, name, x, y, tw, th, tz)
    inner:drawRect(x - 3, y - 1, tw + 6, th + 2, 0.6, 0, 0, 0)
    drawMapText(inner, name, x, y, 1, 1, 1, 0.95, UIFont.Small, tz)
end

-- 外部自訂區域名稱不重疊（ZoneNamesFar 開時；2026-11-11 使用者選定）：照 zones 順序先到先得，
-- 標籤（含底墊）和已選中的重疊就不畫。拉遠時名稱是區域繪製最大的成本（2000 筆佔 66–80%），
-- 每幀逐一量測、判斷要畫哪些又太貴，所以選中名單（nm，掛在候選表 ce 上）只在資料變了才重挑：
--   · 名單從 provider 的全部 zone 挑、不看視窗，佔位用「以世界原點投影」的座標（仿射的線性
--     部分）：平移不換名單，沿用快取與每幀現挑逐筆相同（A16-1）。從視窗候選挑的話，候選框
--     上次在哪裡重建會改變結果，平移時名稱會換。視窗外的名稱同樣佔位，所以露出半截也畫、
--     由 stencil 裁掉（drawZoneNameWinners）；
--   · 兩段失效鍵。pool（有名稱、類別沒停用的 zone 的快照：序號、名稱、rects[1] 中心；距離閘
--     開著時只留離建表時玩家位置「顯示距離＋16 格」內的）：zones 表、類別集、距離閘參數、
--     1 秒 TTL（外部 addon 可原地改表，同 zcCandidates）、玩家移動超過 16 格。名單：縮放、
--     文字倍率、投影（當幀仿射係數差超過縮放的 5%：切換等軸測、地圖 API 剛就緒；5% 遠大於
--     float32 取樣誤差），距離閘開著時加玩家座標（精確判距）——pool 是精確通過者的超集，
--     玩家走動時只重排 pool；
--   · TTL 到期只重掃 pool：快照逐筆沒變就沿用名單，不重挑。重挑比重掃貴好幾倍（近看時
--     2000 筆全部選中、每個都要登記佔位格），每秒做一次會變成固定的卡頓。距離閘開著時
--     一律重挑：判距讀的 distRects／其他 rects 不在快照裡，而這時 pool 本來就小；
--   · 佔位係數另用 ZN_BASE 格的長基線求：deriveAffine 的 1 格基線吃 float32 取樣誤差（拉遠時
--     約 0.2%），錨點一換，相距不到 1 px 的兩個名稱會互換；
--   · 128×32 px 的格是空間索引（每格一條鏈，重建不配置小表）：挑的時候格內逐一比實際矩形
--     （原型直接以格判重疊，同格但不相交的短名稱會被誤擋），畫的時候只查視窗蓋到的格。
--     取格號前加 ZN_OFF 讓座標恆為正：Kahlua 的 % 對負數向零取整。
-- 各 provider 各自挑，不跨 provider 比。
local ZN_CELL_W, ZN_CELL_H, ZN_OFF, ZN_BASE = 128, 32, 16777216, 4096
local function zoneNameWinners(inner, ce, zones, disCats, gd2, tz, th, tm, fr)
    local nm = ce.nm
    local now = getTimestampMs()
    local scale, ppx, ppy = fr.scale, fr.ppx, fr.ppy
    local poolOk = nm ~= nil and rawequal(nm.zones, zones) and nm.disCats == disCats and nm.gd2 == gd2
        and now >= nm.builtMs and now - nm.builtMs < ZC_TTL_MS
    if poolOk and gd2 then
        local dx, dy = ppx - nm.ax, ppy - nm.ay
        poolOk = dx * dx + dy * dy <= ZC_MOVE2
    end
    -- 距離閘參數也是名單的鍵（要在下面改寫 nm.gd2 之前比）：關掉距離閘時 pool 快照可能不變，
    -- 但名單原本只收精確距離內的
    local pickOk = nm ~= nil and nm.gd2 == gd2 and nm.scale == scale and nm.tz == tz
        and (not gd2 or (nm.ppx == ppx and nm.ppy == ppy))
    if pickOk then
        local tol = scale * 0.05
        local a, b, c, d = nm.fsxx - fr.sxx, nm.fsxy - fr.sxy, nm.fsyx - fr.syx, nm.fsyy - fr.syy
        pickOk = a < tol and -a < tol and b < tol and -b < tol and c < tol and -c < tol and d < tol and -d < tol
    end
    if poolOk and pickOk then return nm end
    if not nm then
        nm = { pool = {}, pname = {}, pwx = {}, pwy = {}, pn = 0,
            name = {}, wx = {}, wy = {}, tw = {}, x1 = {}, y1 = {}, x2 = {}, y2 = {},
            entK = {}, entNext = {}, seen = {}, gen = 0 }
        ce.nm = nm
    end
    local pool, pname, pwx, pwy = nm.pool, nm.pname, nm.pwx, nm.pwy
    if not poolOk then
        nm.zones, nm.disCats, nm.gd2, nm.builtMs, nm.ax, nm.ay = zones, disCats, gd2, now, ppx, ppy
        local loose2
        if gd2 then
            local r = math.sqrt(gd2) + 16
            loose2 = r * r
        end
        local m, same = 0, true
        for zi = 1, #zones do
            local z = zones[zi]
            local name = z and z.name
            local rects = name and z.rects
            local rc = rects and rects[1]
            if rc and not (disCats and z.category and disCats[z.category])
                and (not loose2 or zoneWithinDist(z, ppx, ppy, loose2, false)) then
                m = m + 1
                local cxw, cyw = (rc.x1 + rc.x2) / 2, (rc.y1 + rc.y2) / 2
                if pool[m] ~= zi or pname[m] ~= name or pwx[m] ~= cxw or pwy[m] ~= cyw then
                    same = false
                    pool[m], pname[m], pwx[m], pwy[m] = zi, name, cxw, cyw
                end
            end
        end
        if nm.pn ~= m then
            same = false
            nm.pn = m
        end
        if same and pickOk and not gd2 then return nm end
    end
    nm.scale, nm.tz, nm.ppx, nm.ppy = scale, tz, ppx, ppy
    nm.fsxx, nm.fsxy, nm.fsyx, nm.fsyy = fr.sxx, fr.sxy, fr.syx, fr.syy
    local mapAPI, acx, acy = inner.mapAPI, fr.acx, fr.acy
    local sxx = (mapAPI:worldToUIX(acx + ZN_BASE, acy) - fr.p0x) / ZN_BASE
    local sxy = (mapAPI:worldToUIY(acx + ZN_BASE, acy) - fr.p0y) / ZN_BASE
    local syx = (mapAPI:worldToUIX(acx, acy + ZN_BASE) - fr.p0x) / ZN_BASE
    local syy = (mapAPI:worldToUIY(acx, acy + ZN_BASE) - fr.p0y) / ZN_BASE
    nm.sxx, nm.sxy, nm.syx, nm.syy = sxx, sxy, syx, syy
    local names, wxs, wys, tws = nm.name, nm.wx, nm.wy, nm.tw
    local x1s, y1s, x2s, y2s = nm.x1, nm.y1, nm.x2, nm.y2
    local entK, entNext = nm.entK, nm.entNext
    local occ = {}
    nm.occ = occ
    local n, ne = 0, 0
    for i = 1, nm.pn do
        local name = pname[i]
        -- 距離閘：rawget 讀當下的 zone（TTL 內被原地移走的格不得觸發第三方 __index）
        local z = gd2 and rawget(zones, pool[i])
        if not gd2 or (z and zoneWithinDist(z, ppx, ppy, gd2, false)) then
            local tw = zoneNameWidth[name]
            if not tw then
                tw = tm:MeasureStringX(UIFont.Small, name)
                zoneNameWidth[name] = tw
            end
            tw = tw * tz
            local cxw, cyw = pwx[i], pwy[i]
            -- 底墊範圍同 drawZoneName（左右各外擴 3、上下各 1）
            local lx = cxw * sxx + cyw * syx - tw / 2 - 3
            local ly = cxw * sxy + cyw * syy - th / 2 - 1
            local rx, ry = lx + tw + 6, ly + th + 2
            local v = lx + ZN_OFF
            local gx1 = (v - v % ZN_CELL_W) / ZN_CELL_W
            v = rx + ZN_OFF
            local gx2 = (v - v % ZN_CELL_W) / ZN_CELL_W
            v = ly + ZN_OFF
            local gy1 = (v - v % ZN_CELL_H) / ZN_CELL_H
            v = ry + ZN_OFF
            local gy2 = (v - v % ZN_CELL_H) / ZN_CELL_H
            local free = true
            for gy = gy1, gy2 do
                for gx = gx1, gx2 do
                    local e = occ[gy * 1048576 + gx]
                    while e do
                        local k = entK[e]
                        if lx < x2s[k] and rx > x1s[k] and ly < y2s[k] and ry > y1s[k] then
                            free = false
                            break
                        end
                        e = entNext[e]
                    end
                    if not free then break end
                end
                if not free then break end
            end
            if free then
                n = n + 1
                names[n], wxs[n], wys[n], tws[n] = name, cxw, cyw, tw
                x1s[n], y1s[n], x2s[n], y2s[n] = lx, ly, rx, ry
                for gy = gy1, gy2 do
                    for gx = gx1, gx2 do
                        local key = gy * 1048576 + gx
                        ne = ne + 1
                        entK[ne], entNext[ne] = n, occ[key] or false
                        occ[key] = ne
                    end
                end
            end
        end
    end
    nm.n = n
    return nm
end

-- 畫選中的名稱：查視窗蓋到的格（多看 2 px），位置用和其他 pass 相同、以視野中心為錨的公式。
-- 標籤和地圖框有交集就畫；第一個超出框的標籤才開 stencil（旗標同 fill pass，記在 inner 上，
-- 由呼叫端無條件清除）。名稱與位置是挑的時候記下的，外部 addon 原地改表最多晚 1 秒（TTL）
local function drawZoneNameWinners(inner, nm, fr, th, tz)
    local w, h = inner.width, inner.height
    local acx, acy = fr.acx, fr.acy
    local p0x, p0y, sxx, sxy, syx, syy = fr.p0x, fr.p0y, fr.sxx, fr.sxy, fr.syx, fr.syy
    -- 視窗左上角在佔位座標系的位置（已加 ZN_OFF）
    local ox = acx * nm.sxx + acy * nm.syx - p0x + ZN_OFF
    local oy = acx * nm.sxy + acy * nm.syy - p0y + ZN_OFF
    local v = ox - 2
    local gx1 = (v - v % ZN_CELL_W) / ZN_CELL_W
    v = ox + w + 2
    local gx2 = (v - v % ZN_CELL_W) / ZN_CELL_W
    v = oy - 2
    local gy1 = (v - v % ZN_CELL_H) / ZN_CELL_H
    v = oy + h + 2
    local gy2 = (v - v % ZN_CELL_H) / ZN_CELL_H
    -- 一個名稱跨好幾格：用幀號標記，每幀只畫一次
    local gen = nm.gen + 1
    nm.gen = gen
    local occ, entK, entNext, seen = nm.occ, nm.entK, nm.entNext, nm.seen
    local names, wxs, wys, tws = nm.name, nm.wx, nm.wy, nm.tw
    for gy = gy1, gy2 do
        local row = gy * 1048576
        for gx = gx1, gx2 do
            local e = occ[row + gx]
            while e do
                local k = entK[e]
                if seen[k] ~= gen then
                    seen[k] = gen
                    local tw = tws[k]
                    local dx, dy = wxs[k] - acx, wys[k] - acy
                    local cx = p0x + dx * sxx + dy * syx - tw / 2
                    local cy = p0y + dx * sxy + dy * syy - th / 2
                    if cx + tw + 3 > 0 and cx - 3 < w and cy + th + 1 > 0 and cy - 1 < h then
                        if not inner._minidoracatZoneStencilOn
                            and (cx - 3 < 0 or cy - 1 < 0 or cx + tw + 3 > w or cy + th + 1 > h) then
                            inner:setStencilRect(0, 0, w, h)
                            inner._minidoracatZoneStencilOn = true
                        end
                        drawZoneName(inner, names[k], cx, cy, tw, th, tz)
                    end
                end
                e = entNext[e]
            end
        end
    end
end

-- 框線＋名稱：複用 drawClippedEdge（Liang-Barsky Lua 裁切）畫每 rect 四邊；
-- 名稱畫在第一個 rect 中心（底墊同 drawMapBounds；⚠ drawRect 參數序 a,r,g,b）
local function drawZoneLines(inner)
    if #registeredZoneProviders == 0 then return end
    local w, h = inner.width, inner.height
    local tm = getTextManager()
    local tz = mapTextZoom()
    local th = tm:getFontHeight(UIFont.Small) * tz
    -- 視野預裁與共用量同 drawZoneFillBody（zoneFrame）
    local fr = zoneFrame(inner)
    local scale = fr.scale
    local vMinX, vMaxX, vMinY, vMaxY = fr.vMinX, fr.vMaxX, fr.vMinY, fr.vMaxY
    local acx, acy = fr.acx, fr.acy
    local p0x, p0y, sxx, sxy, syx, syy = fr.p0x, fr.p0y, fr.sxx, fr.sxy, fr.syx, fr.syy
    local ppx, ppy, pdist2, zdist2, poiBlocked, zoneBlocked =
        fr.ppx, fr.ppy, fr.pdist2, fr.zdist2, fr.poiBlocked, fr.zoneBlocked
    for pi = 1, #registeredZoneProviders do
        local provider = registeredZoneProviders[pi]
        -- 閘門（同 drawZoneFill）：「顯示在」這張地圖的格＋per-provider 母開關（providerShown）＋
        -- 距離閘：外部走自訂區域距離、internal 走 POI 顯示距離（皆含全域上限＋玩家
        -- 滑條；該類距離啟用但缺玩家＝fail closed）
        local gd2, gBlocked
        if provider.internal then gd2, gBlocked = pdist2, poiBlocked
        else gd2, gBlocked = zdist2, zoneBlocked end
        local pok, zones
        if not gBlocked and providerShown(fr, provider) then
            -- A2：每個 provider 個別 pcall，壞的跳過續跑下一個（附 owner，log-once）
            pok, zones = pcall(provider.fn)
        end
        if pok == false then
            zoneProviderErrorOnce(inner, provider.owner, zones)
        elseif type(zones) == "table" and zones.hasLine ~= false then -- ZR-1（同 fill pass）
            local disCats = not provider.internal and zoneDisabledCats() or nil
            -- 外部自訂區域名稱總開關；internal POI 名稱不受影響。
            local namesOn = provider.internal or getBoolOption("ZoneNames", true)
            -- 名稱遠距顯示（ZoneNamesFar，預設開；僅外部 zone）：開著時外部名稱任何縮放都畫、
            -- 改走迴圈後的不重疊名單（zoneNameWinners），迴圈只畫框線；關掉時沿用逐 zone 的舊規則
            -- （帶 lodRect 的小區域只在細節檔畫名稱、標籤要完整落在視窗內）。總開關關閉時兩者都不畫
            local nameFar = namesOn and not provider.internal
                and getBoolOption("ZoneNamesFar", true)
            local loopNames = namesOn and not nameFar
            local cand, ce = zcCandidates(inner, provider, zones, disCats, scale,
                vMinX, vMaxX, vMinY, vMaxY, ppx, ppy, gd2)
            -- 中／遠距 lodRect zone 不畫框線、迴圈也不畫它的名稱（下方 midFar 條件恆擋），只掃地標
            if provider.internal and scale < ZONE_LOD_DETAIL then cand = ce.noLod end
            for ci = 1, #cand do
                local z = rawget(zones, cand[ci]) or ZC_EMPTY -- rawget: stale slot 不得觸發第三方 __index（codex review）
                local border, rects = z.border, z.rects
                local lod = z.lodRect
                -- 框線與名稱解耦：borderAlpha==0 只代表「不畫框」，不該連坐名稱——
                -- POI 區塊模式是純色塊＋名稱（無框線），Zones addon 也允許
                -- borderAlpha=0 而其 name 是必填欄位。本段兩件事各自的條件：
                --   框線 → drawEdges（有 border 且 alpha 非 0）
                --   名稱 → z.name（下方另有細節檔與螢幕裁切判定）
                -- 兩者皆無則整段跳過。LOD zone 的框線僅細節檔畫（中距的聯集框
                -- 純填色——該縮放下框線是雜訊）；迴圈裡的名稱（內部 POI、ZoneNamesFar
                -- 關的外部 zone）同樣僅細節檔畫，防洗版；zone 另過該 provider 的
                -- 顯示距離閘（not gd2 先行短路，閘未啟用不付逐 zone 呼叫）
                local midFar = lod ~= nil and scale < ZONE_LOD_DETAIL
                local drawEdges = border and z.borderAlpha ~= 0 and not midFar
                if rects and not midFar and (drawEdges or (loopNames and z.name))
                    and not (disCats and z.category and disCats[z.category])
                    and (not gd2 or zoneWithinDist(z, ppx, ppy, gd2, provider.internal)) then
                    local r, g, b, a
                    if drawEdges then r, g, b, a = border.r, border.g, border.b, z.borderAlpha end
                    local zoneVisible = false
                    -- name-only zone（POI 區塊模式）免整組 quad 投影（ZR-4）：名稱的
                    -- 繪製條件（標籤完整落窗內，見下方界檢）嚴格強於 zoneVisible，
                    -- 以 rects[1] 的世界預裁充當 zoneVisible 即可——輸出逐像素不變。
                    -- rects[1] 判 nil：空 rects（外部 addon 可給）靜默跳過，不得
                    -- nil 解參考打死整個 pass（codex review mutation probe 實證）。
                    -- 註：舊碼此處有 lod+中距→lodSingle 的分支，但上面的 gate 已排除
                    -- 「有 lod 且 scale < DETAIL」，該分支永不成立，隨改寫刪去
                    if not drawEdges then
                        local rc0 = rects[1]
                        zoneVisible = rc0 ~= nil and rc0.x2 >= vMinX and rc0.x1 <= vMaxX
                            and rc0.y2 >= vMinY and rc0.y1 <= vMaxY
                    end
                    local rn = drawEdges and #rects or 0
                    for ri = 1, rn do
                        local rc = rects[ri]
                        -- 世界座標預裁（被裁者投影後必在窗外，zoneVisible 語意不變）
                        if rc.x2 >= vMinX and rc.x1 <= vMaxX and rc.y2 >= vMinY and rc.y1 <= vMaxY then
                            local dx1, dy1 = rc.x1 - acx, rc.y1 - acy
                            local dx2, dy2 = rc.x2 - acx, rc.y2 - acy
                            local ux1, uy1 = p0x + dx1 * sxx + dy1 * syx, p0y + dx1 * sxy + dy1 * syy
                            local ux2, uy2 = p0x + dx2 * sxx + dy1 * syx, p0y + dx2 * sxy + dy1 * syy
                            local ux3, uy3 = p0x + dx2 * sxx + dy2 * syx, p0y + dx2 * sxy + dy2 * syy
                            local ux4, uy4 = p0x + dx1 * sxx + dy2 * syx, p0y + dx1 * sxy + dy2 * syy
                            -- A3：投影後 AABB 早退（同 drawZoneFill）——略過離屏 rect 的
                            -- clipSegment＋drawLine；zoneVisible 記住至少一 rect 落在視窗內
                            -- 純 Lua min/max 比較鏈（ZR-2，同 halo 段註解）
                            local minx, maxx = ux1, ux1
                            if ux2 < minx then minx = ux2 elseif ux2 > maxx then maxx = ux2 end
                            if ux3 < minx then minx = ux3 elseif ux3 > maxx then maxx = ux3 end
                            if ux4 < minx then minx = ux4 elseif ux4 > maxx then maxx = ux4 end
                            local miny, maxy = uy1, uy1
                            if uy2 < miny then miny = uy2 elseif uy2 > maxy then maxy = uy2 end
                            if uy3 < miny then miny = uy3 elseif uy3 > maxy then maxy = uy3 end
                            if uy4 < miny then miny = uy4 elseif uy4 > maxy then maxy = uy4 end
                            if maxx >= 0 and minx <= w and maxy >= 0 and miny <= h then
                                zoneVisible = true
                                if drawEdges then
                                    drawClippedEdge(inner, ux1, uy1, ux2, uy2, r, g, b, a)
                                    drawClippedEdge(inner, ux2, uy2, ux3, uy3, r, g, b, a)
                                    drawClippedEdge(inner, ux3, uy3, ux4, uy4, r, g, b, a)
                                    drawClippedEdge(inner, ux4, uy4, ux1, uy1, r, g, b, a)
                                end
                            end
                        end
                    end
                    -- 名稱畫在第一個 rect 的中心，僅中心落在視窗內才畫；
                    -- 整區離屏（無 rect 在窗內）連名稱測量都省——名稱中心落在窗內必然使該
                    -- rect AABB 與視窗相交，故 zoneVisible 為真，不影響應畫的名稱
                    local name = loopNames and z.name or nil
                    local rc = rects[1]
                    if name and rc and zoneVisible then
                        -- 量測惰性快取（ZR-4）：renderer 自有、以名稱字串為 key——
                        -- 不得寫回 provider 的 zone 表（API 明定對回傳只讀不改；寫入
                        -- 會與 addon 同名欄位碰撞、對 __newindex 保護表拋錯，codex
                        -- review 抓出）。鍵集有界（POI 20 類名＋自訂區域名，隨
                        -- zone 總量上限）；addon 改 z.name 換字串＝新 key，自然正確；
                        -- 字型倍率改動 PZ 慣例需重啟
                        local tw = zoneNameWidth[name]
                        if not tw then
                            tw = tm:MeasureStringX(UIFont.Small, name)
                            zoneNameWidth[name] = tw
                        end
                        tw = tw * tz
                        local cxw, cyw = (rc.x1 + rc.x2) / 2, (rc.y1 + rc.y2) / 2
                        local cx = p0x + (cxw - acx) * sxx + (cyw - acy) * syx - tw / 2
                        local cy = p0y + (cxw - acx) * sxy + (cyw - acy) * syy - th / 2
                        if cx >= 2 and cy >= 2 and cx + tw <= inner.width - 2 and cy + th <= inner.height - 2 then
                            drawZoneName(inner, name, cx, cy, tw, th, tz)
                        end
                    end
                end
            end
            -- ZoneNamesFar 開：外部名稱畫在這個 provider 的框線之上。stencil 開了就一定清
            -- （同 drawZoneFill 的 A1：繪製出錯也不得漏 clear），錯誤再交回 safeDrawZone。
            -- 地圖 API 未就緒（投影全回 0，見 zoneFrame）時不畫：名單不看視窗，全部名稱會疊在同一點
            if nameFar and (fr.sxx ~= 0 or fr.sxy ~= 0) then
                local nm = zoneNameWinners(inner, ce, zones, disCats, gd2, tz, th, tm, fr)
                if nm.n > 0 then
                    inner._minidoracatZoneStencilOn = false
                    local ok, err = pcall(drawZoneNameWinners, inner, nm, fr, th, tz)
                    if inner._minidoracatZoneStencilOn then
                        inner._minidoracatZoneStencilOn = false
                        inner:clearStencilRect()
                    end
                    if not ok then error(err, 0) end
                end
            end
        end
    end
end

-- Zone 繪製呼叫端共用：pcall 包裹＋首次錯誤記 log（同動物圖標 log-once 策略）——
-- provider 是外部 addon 程式碼，拋錯不得拖垮整張地圖 prerender；旗標記在 inner 實例上
local function safeDrawZone(inner, fn, flagKey)
    local ok, err = pcall(fn, inner)
    if not ok and not inner[flagKey] then
        inner[flagKey] = true
        log("Zone layer draw failed: " .. tostring(err))
    end
end

-- 地下設施「↓」角標：右下黑底小方塊＋白色下箭頭（幾何自縮放不吃字型）。
-- 尺寸由呼叫端給；地圖圖標 pass 與世界地圖圖例（_Legend.lua）共用同一畫法
local function drawBasementBadge(el, bx0, by0, bs, a)
    el:drawRect(bx0, by0, bs, bs, 0.8 * a, 0, 0, 0)
    local mx = bx0 + bs / 2
    local byb = by0 + bs - 2
    el:drawLine(nil, mx, by0 + 2, mx, byb, 1, a, 1, 1, 1)
    el:drawLine(nil, bx0 + 2, byb - 3, mx, byb, 1, a, 1, 1, 1)
    el:drawLine(nil, mx, byb, bx0 + bs - 2, byb - 3, 1, a, 1, 1, 1)
end

-- 圖標名稱提示文字：內建資源點＝類別名（地下設施加「（地下室）」，與搜尋結果同字），
-- 房間資料版一筆有多個類別時＝provider 備好的 tip（「A / B」，整棟的類別），
-- 外部 zone＝它的 name；都沒有就不提示。類別名依類別快取（語系 session 內不變）
local iconTipByCat = {}
local function iconTipText(z, internal)
    if not internal then
        local n = z.name
        if type(n) == "string" and n ~= "" then return n end
        return nil
    end
    if z.tip then return z.tip end
    local cat = z.category
    if type(cat) ~= "string" then return nil end
    local key = z.basement and (cat .. "|b") or cat
    local text = iconTipByCat[key]
    if text == nil then
        local cats = MinidoracatMiniMapPOICategories and MinidoracatMiniMapPOICategories.CATEGORIES
        local def = cats and cats[cat]
        text = def and getText(def.nameKey) or false
        if text and z.basement then text = text .. getText("UI_MinidoracatMiniMap_SearchBasement") end
        iconTipByCat[key] = text
    end
    return text or nil
end

-- 名稱提示：深底白字畫在圖標正上方，貼頂改畫在下方，左右夾進地圖；字級跟「地圖文字大小」
local function drawIconTip(inner, text, ix, iy, s)
    local tm = getTextManager()
    local tz = mapTextZoom()
    local tw = zoneNameWidth[text] -- 與區塊名稱共用量測快取（同字型、同字串鍵）
    if not tw then
        tw = tm:MeasureStringX(UIFont.Small, text)
        zoneNameWidth[text] = tw
    end
    tw = tw * tz
    local th = tm:getFontHeight(UIFont.Small) * tz
    local tx = ix + s / 2 - tw / 2
    local ty = iy - th - 6
    if ty < 2 then ty = iy + s + 4 end
    if tx > inner.width - tw - 4 then tx = inner.width - tw - 4 end
    if tx < 4 then tx = 4 end
    tx, ty = tx - tx % 1, ty - ty % 1 -- 點陣字落在整數像素才不糊（兩者此處皆為正）
    inner:drawRect(tx - 4, ty - 2, tw + 8, th + 4, 0.8, 0, 0, 0)
    drawMapText(inner, text, tx, ty, 1, 1, 1, 1, UIFont.Small, tz)
end

-- 最後畫的那顆內建資源點圖標若壓在指標下，記在這裡（drawZoneIcons 存到 inner._minidoracatPoiHit，地圖右鍵用）
local iconHitZone = nil
-- 畫一顆 zone 圖標（兩條迭代路徑共用）；指標壓在這顆上時回提示文字。
-- 內建資源點帶 mark（_Cleared.lua 代碼 1 去過、2 已清空、3 隊友已清空、4 已刷新，依本機玩家）：已清空變淡
-- （alpha×0.4）；noBadge 為假才在左上畫角標（拉遠去重疊或圖標小於 12 px 只變淡，_ClearedUI.lua clearedBadge）
local function drawZoneIcon(inner, z, icon, ix, iy, s, ia, hx, hy, internal, noBadge)
    local mk = internal and z.mark
    local code = mk and mk[inner.playerNum or 0]
    local a = (code == 2 or code == 3) and ia * 0.4 or ia
    inner:drawTextureScaled(icon.tex, ix, iy, s, s, a, icon.r, icon.g, icon.b)
    if z.basement then
        -- 地下條目（POI v3 basement 欄）＝「設施在地下層」，地上可能是
        -- 別的建築。尺寸夾限（review：s=8 時固定 7px 塊蓋掉 77%
        -- 圖標面積、剪影不可辨）：0.45s 夾 [5,9]——
        -- s=8→5px（39%）、s=18→8px、s=48 封頂 9px
        local bs = math.floor(s * 0.45)
        if bs < 5 then bs = 5 end
        if bs > 9 then bs = 9 end
        drawBasementBadge(inner, ix + s - bs, iy + s - bs, bs, ia)
    end
    if code and not noBadge and Core.clearedBadge then
        Core.clearedBadge(inner, code, ix, iy, s, ia)
        local seen = inner._minidoracatMarkSeen -- 世界地圖圖例只列畫面上出現過的狀態
        if seen then seen[code] = true end
    end
    if hx and hx >= ix and hx < ix + s and hy >= iy and hy < iy + s then
        local text = iconTipText(z, internal)
        if internal then
            iconHitZone = z
            if text and Core.clearedTip then text = Core.clearedTip(inner.playerNum or 0, z, text) end
        end
        return text
    end
    return nil
end

-- 圖標 pass（與 linePass 同層）：zone 帶 icon={tex,r,g,b} 時，每 rect 中心投影，
-- 中心點落在視窗內才畫 18px 染色圖標（DrawTextureScaled 引數序 tex,x,y,w,h,a,r,g,b——
-- 同 adotsDrawGlyph 的白剪影染色手法；tex 由 provider 於建快取時 getTexture 解好，
-- 未齊者 icon 留 nil，這裡自然跳過）。fill/line/icon 三 pass 對 ZoneLayer/per-provider
-- 母開關的閘門一致。
local function drawZoneIcons(inner)
    if #registeredZoneProviders == 0 then return end
    local w, h = inner.width, inner.height
    -- 大小/透明度滑條每 pass 讀一次（0.9.0）：內建 POI 跟 PoiIconSize、外部自訂區域跟
    -- ZoneIconSize（兩者預設 18＝同 ESC 頁 addSlider 預設）；透明度兩者共用 PoiIconAlpha
    local sPoi = getSliderValue("PoiIconSize", 18, 8, 48)
    local sZone = getSliderValue("ZoneIconSize", 18, 8, 48)
    local ia = getSliderValue("PoiIconAlpha", 100, 10, 100) / 100
    local s, half, hitS
    -- 視野預裁與共用量見 zoneFrame（POI 擴至 ~1700 筆後，逐 rect 先投影再裁會付 ~3.4k 次/幀的
    -- Kahlua→Java worldToUI 呼叫）：rect 與可視外接框不相交者直接跳過。框是視窗四邊形的超集，
    -- 被裁者其 rect 中心必在窗外，而下方螢幕裁切要求中心深入視窗 half+1px 才畫——預裁純省投影、
    -- 不改變畫面；此論證依賴「繪製 ⇒ 中心在窗內」，若日後放寬成「圖標矩形相交即畫」預裁即失效。
    -- 兩表面相容依據：ISWorldMap.lua:268 與 ISMiniMap.lua:192 同走 getAPIv3()，
    -- V3⊂V2⊂V1，2 參 uiToWorldX/Y 是 UIWorldMapV1.java:286-296 同一份繼承實作；
    -- 資料未就緒時回 0.0F 不丟例外（與 worldToUI 同守衛），退化為全裁＝與舊碼
    -- 的全裁行為一致。回歸測試見 scripts/test_zone_render.lua A5。
    local fr = zoneFrame(inner)
    local scale = fr.scale
    -- 中/遠距（<細節檔）對 lodRect zone 啟用圖標去重疊；細節檔全畫
    local declutter = scale < ZONE_LOD_DETAIL
    iconGridGen = iconGridGen + 1
    local vMinX, vMaxX, vMinY, vMaxY = fr.vMinX, fr.vMaxX, fr.vMinY, fr.vMaxY
    local acx, acy = fr.acx, fr.acy
    local p0x, p0y, sxx, sxy, syx, syy = fr.p0x, fr.p0y, fr.sxx, fr.sxy, fr.syx, fr.syy
    local ppx, ppy, pdist2, zdist2, poiBlocked, zoneBlocked =
        fr.ppx, fr.ppy, fr.pdist2, fr.zdist2, fr.poiBlocked, fr.zoneBlocked
    -- 名稱提示：指標（滑鼠／手把準星）下最上層、也就是最後畫的那顆圖標
    local hx, hy = iconPointer(inner)
    local hitText, hitX, hitY
    iconHitZone = nil
    local seen = inner._minidoracatMarkSeen
    if inner == ISWorldMap_instance then
        seen = seen or {}
        seen[1], seen[2], seen[3], seen[4] = false, false, false, false
        inner._minidoracatMarkSeen = seen
    end
    for pi = 1, #registeredZoneProviders do
        local provider = registeredZoneProviders[pi]
        s = provider.internal and sPoi or sZone
        half = s / 2
        local noBadge = declutter or s < 12
        -- 閘門（同 drawZoneFill）：「顯示在」這張地圖的格＋per-provider 母開關（providerShown）＋
        -- 距離閘：外部走自訂區域距離、internal 走 POI 顯示距離（皆含全域上限＋玩家
        -- 滑條；該類距離啟用但缺玩家＝fail closed）
        local gd2, gBlocked
        if provider.internal then gd2, gBlocked = pdist2, poiBlocked
        else gd2, gBlocked = zdist2, zoneBlocked end
        local pok, zones
        if not gBlocked and providerShown(fr, provider) then
            pok, zones = pcall(provider.fn)
        end
        if pok == false then
            zoneProviderErrorOnce(inner, provider.owner, zones)
        elseif type(zones) == "table" and zones.hasIcon ~= false then -- ZR-1（同 fill pass）
            local disCats = not provider.internal and zoneDisabledCats() or nil
            local cand, ce = zcCandidates(inner, provider, zones, disCats, scale,
                vMinX, vMaxX, vMinY, vMaxY, ppx, ppy, gd2)
            if provider.internal and not gd2 and ce.icFast then
                -- 內部 provider 快速路徑：錨點中心與 lod 旗標在 zcCandidates 重建時已算好（公式同下方
                -- 通用路徑）。省略世界預裁——被裁者中心必在窗外、螢幕裁切本就擋下，繪製與去重疊結果不變
                local icZ, icX, icY, icLod = ce.icZ, ce.icX, ce.icY, ce.icLod
                for k = 1, ce.icN do
                    local cxw, cyw = icX[k], icY[k]
                    local cx = p0x + (cxw - acx) * sxx + (cyw - acy) * syx
                    local cy = p0y + (cxw - acx) * sxy + (cyw - acy) * syy
                    local ix, iy = cx - half, cy - half
                    if ix >= 1 and iy >= 1 and ix + s <= w - 1 and iy + s <= h - 1 then
                        local ok = true
                        if declutter and icLod[k] then
                            local gkey = ((cx - cx % s) / s) * 100000 + (cy - cy % s) / s
                            if iconGrid[gkey] == iconGridGen then
                                ok = false
                            else
                                iconGrid[gkey] = iconGridGen
                            end
                        end
                        if ok then
                            local z = rawget(zones, icZ[k]) or ZC_EMPTY
                            local icon = z.icon
                            if icon then
                                local text = drawZoneIcon(inner, z, icon, ix, iy, s, ia, hx, hy, true, noBadge)
                                if text then hitText, hitX, hitY, hitS = text, ix, iy, s end
                            end
                        end
                    end
                end
                cand = ZC_EMPTY -- 通用路徑整段略過
            end
            for ci = 1, #cand do
                local z = rawget(zones, cand[ci]) or ZC_EMPTY -- rawget: stale slot 不得觸發第三方 __index（codex review）
                local icon, rects = z.icon, z.rects
                -- zone 過該 provider 的顯示距離閘（與 fill/lines 同判定，整棟一致
                -- 顯隱；not gd2 先行短路——閘未啟用不付逐 zone 呼叫）
                if icon and icon.tex and rects
                    and not (disCats and z.category and disCats[z.category])
                    and (not gd2 or zoneWithinDist(z, ppx, ppy, gd2, provider.internal)) then
                    -- iconOnce（POI v3 逐房間矩形）：圖標只畫在 rects[1]（provider
                    -- 保證是最大房間），避免一棟 200+ 房間疊 200 顆圖標；預裁與
                    -- 螢幕裁切照常作用於該矩形。選配 iconRect 覆寫第一顆的錨點
                    -- （POI 整棟外框模式：框是整棟、圖標仍釘在最大房間）
                    local rn = z.iconOnce and 1 or #rects
                    for ri = 1, rn do
                        -- iconRect 四欄齊備才採用，否則回退 rects[ri]：這是新公開的
                        -- 選配欄位，殘缺表（如 { x1 = 40 }）會在下方比較時 nil 比數字
                        -- 拋錯，而 safeDrawZone 包的是整個 pass——一個壞 addon 會讓當幀
                        -- 所有 provider 的圖標全滅（codex review）
                        local ir = ri == 1 and z.iconRect or nil
                        local rc = rects[ri]
                        if ir and ir.x1 and ir.y1 and ir.x2 and ir.y2 then rc = ir end
                        -- rc 判 nil：iconOnce＋空 rects（外部 addon 可給）時 rn=1 但
                        -- rects[1]=nil，缺守衛會 nil deref 打死整幀所有 provider 的圖標
                        if rc and rc.x2 >= vMinX and rc.x1 <= vMaxX and rc.y2 >= vMinY and rc.y1 <= vMaxY then
                            local cxw, cyw = (rc.x1 + rc.x2) / 2, (rc.y1 + rc.y2) / 2
                            local cx = p0x + (cxw - acx) * sxx + (cyw - acy) * syx
                            local cy = p0y + (cxw - acx) * sxy + (cyw - acy) * syy
                            -- 整矩形裁切（同動物圖標 :2670 手法，留 1px 邊）：只查中心會讓
                            -- 圖標半寬溢出地圖框（codex review 抓出）
                            local ix, iy = cx - half, cy - half
                            if ix >= 1 and iy >= 1 and ix + s <= w - 1 and iy + s <= h - 1 then
                                local ok = true
                                if declutter and z.lodRect then
                                    -- 同格已有圖標＝視覺不可分辨，跳過繪製；gen 標記
                                    -- 免逐幀清表。細節檔（declutter=false）全畫
                                    -- ZR-2 純 Lua floor（cx/cy 經螢幕界檢後恆正；s 為整數
                                    -- 滑條值，% 是 VM opcode 非跨界，恆等式對整數 s 精確）
                                    local gkey = ((cx - cx % s) / s) * 100000 + (cy - cy % s) / s
                                    if iconGrid[gkey] == iconGridGen then
                                        ok = false
                                    else
                                        iconGrid[gkey] = iconGridGen
                                    end
                                end
                                if ok then
                                    local text = drawZoneIcon(inner, z, icon, ix, iy, s, ia, hx, hy, provider.internal,
                                        noBadge)
                                    if text then hitText, hitX, hitY, hitS = text, ix, iy, s end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    inner._minidoracatPoiHit, inner._minidoracatPoiHitFrame = iconHitZone, inner._minidoracatFrame
    -- 命中點是不是畫面中央（手把準星）：手把 A 選單只認準星下的圖標（_WorldMapNav.lua）
    inner._minidoracatPoiHitCenter = hx == inner.width / 2 and hy == inner.height / 2
    if hitText then drawIconTip(inner, hitText, hitX, hitY, hitS) end
end
-- test:zone-render:end

-- 跨檔匯出：主檔 prerender wrap 經 Core.drawZonePass 呼叫時查表（載入序在本檔之後）
Core.safeDrawZone = safeDrawZone
Core.drawZoneFill = drawZoneFill
Core.drawZoneLines = drawZoneLines
Core.drawZoneIcons = drawZoneIcons
Core.drawBasementBadge = drawBasementBadge -- _Legend.lua：圖例的地下設施列
Core.drawZoneIcon = drawZoneIcon -- _Settings.lua：效果預覽與地圖同一套圖標畫法
Core.drawZoneName = drawZoneName
Core.zoneFrame = zoneFrame -- _Markers.lua、_Nav.lua：同幀共用的視野仿射，畫面外的 marker 與其他玩家先剔除
