-- 搜尋純函式離線測試（座標判別＋有界最近-N 插入）。
-- 用法：lua scripts/test_search_logic.lua
-- 抽段執行 _Search.lua 的「解析與搜尋」區（同 test_layer_tail 抽段模式）。
-- 注意：desktop Lua 字串是 byte 語義，全形逗號（U+FF0C=3 bytes）在 desktop
-- 走 byte 白名單失敗→nil（當關鍵字）；遊戲內 Kahlua 是 UTF-16 unit 語義、
-- 碼位 65292 命中白名單→座標。此差異僅影響全形路徑，ASCII 路徑兩端同義，
-- 本測試只斷言 ASCII 路徑與 boundedInsert。
local mainPath = arg[1] or
    "MOD/MinidoracatMiniMapFor42/Contents/mods/MinidoracatMiniMapFor42/42/media/lua/client/MinidoracatMiniMap_Search.lua"
local f = assert(io.open(mainPath, "rb"))
local source = f:read("*a"):gsub("\r\n", "\n")
f:close()

-- 抽段：SEP_CODES 起、到「結果列最終化」註解前（含 extractNums/parseCoords/
-- dist2/fmtDist/kindTag/boundedInsert 定義；kindTag 引用 getText 但不執行）
local seg = source:match("(local SEP_CODES.-)\n%-%- 結果列最終化")
assert(seg, "找不到解析區段（_Search.lua 結構變了？同步更新本測試錨點）")
-- 抽段 2：winSelectedItem（純表操作防呆——info 列/nil 座標拒絕；review blocking 回歸鎖）
local seg2 = source:match("(local function winSelectedItem.-\nend)\n")
assert(seg2, "找不到 winSelectedItem 區段")
seg = seg .. "\n" .. seg2
    .. "\nreturn { parseCoords = parseCoords, boundedInsert = boundedInsert, winSelectedItem = winSelectedItem }"
local chunk = assert((loadstring or load)(seg, "search-logic"))
local M = chunk()

local function eq(a, b, msg)
    if a ~= b then error(msg .. "：期望 " .. tostring(b) .. " 得到 " .. tostring(a), 2) end
end

-- 座標判別：三種支援格式
local x, y = M.parseCoords("12895,3499")
eq(x, 12895, "逗號格式 x"); eq(y, 3499, "逗號格式 y")
x, y = M.parseCoords("12895 - 3499 - 0")
eq(x, 12895, "破折號格式 x"); eq(y, 3499, "破折號格式 y")
x, y = M.parseCoords("10980,9679,0")
eq(x, 10980, "三元組 x"); eq(y, 9679, "三元組 y")
-- 小數 floor（家規：%d 只餵整數）
x, y = M.parseCoords("12895.5, 3499.9")
eq(x, 12895, "小數 floor x"); eq(y, 3499, "小數 floor y")
-- 拒絕：含字母/中文→關鍵字
eq(M.parseCoords("KY-841"), nil, "字母拒絕")
eq(M.parseCoords("1394\229\143\183\229\133\172\232\183\175"), nil, "中文拒絕") -- "1394號公路" UTF-8 bytes
eq(M.parseCoords("12895"), nil, "單一數字拒絕")
eq(M.parseCoords(""), nil, "空字串拒絕")
-- 有限值防線（codex review blocking：超長數字串 Double.parseDouble→Infinity，
-- floor 不除，會寫進持久 modData／分享封包）
eq(M.parseCoords(string.rep("9", 400) .. ",3499"), nil, "Infinity 拒絕")
eq(M.parseCoords("2000000000, 3499"), nil, "超上限拒絕")

-- boundedInsert：升冪有界
local arr = {}
local ds = { 50, 10, 90, 30, 70, 20, 80, 40, 60, 5 }
for i = 1, #ds do
    M.boundedInsert(arr, 5, { d = ds[i], tag = ds[i] })
end
eq(#arr, 5, "容量上限")
local expect = { 5, 10, 20, 30, 40 }
for i = 1, 5 do
    eq(arr[i].d, expect[i], "升冪第 " .. i .. " 位")
end
-- 剪枝：滿載插更遠不變
M.boundedInsert(arr, 5, { d = 999, tag = 999 })
eq(#arr, 5, "剪枝後容量")
eq(arr[5].d, 40, "剪枝不改末位")
-- 滿載插更近：擠掉末位
M.boundedInsert(arr, 5, { d = 1, tag = 1 })
eq(arr[1].d, 1, "近點插頭")
eq(arr[5].d, 30, "末位被擠出")

-- winSelectedItem：info 列/壞座標拒絕（review blocking 回歸鎖——clear() 後
-- selected=1 正好是 info 列）
local function fakeWin(item)
    return { list = { selected = 1, items = { { item = item } } } }
end
eq(M.winSelectedItem(fakeWin({ kind = "info", label = "載入中" })), nil, "info 列拒絕")
eq(M.winSelectedItem(fakeWin({ kind = "street", label = "Oak St" })), nil, "缺座標拒絕")
eq(M.winSelectedItem(fakeWin({ kind = "street", x = "12", y = 3 })), nil, "字串座標拒絕")
eq(M.winSelectedItem(fakeWin(nil)), nil, "空 item 拒絕")
eq(M.winSelectedItem({ list = { selected = 99, items = {} } }), nil, "越界選取拒絕")
local okItem = { kind = "poi", label = "藥局", x = 12895, y = 3499 }
eq(M.winSelectedItem(fakeWin(okItem)), okItem, "正常項通過")

-- doSearch 行為鎖（三 lane review 共識缺口：baseHit 前綴語義／地下後綴 label／
-- 短 query 不誤觸）。抽段「結果收集」到 doSearch end＋stub 環境（getText/
-- getTextManager/Core/資料表；desktop lua #字串=bytes、CJK 2 字=6——與 Kahlua
-- 2 units 語義不同，但前綴 sub 比對兩端同義，最小長度斷言用 EN 案例鎖）
do
    local seg3 = source:match("(local function doSearch.-\nend)\n\n%-%-%-")
    assert(seg3, "找不到 doSearch 區段（結構變了？同步更新錨點）")
    local finalizer = assert(source:match("(local function finalizeItem.-\nend)\n"))
    local merger = assert(source:match("(Core%.SearchUI%.mergeStreets = function.-\nend)\n"), "找不到 mergeStreets")
    local sourceHints = assert(source:match("(local streetMapSources.-\nend)\n"))
    local prelude = [[
local function dist2(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    return dx * dx + dy * dy
end
local function parseCoords() return nil end -- 本測試只走關鍵字路徑
local MAX_STREET_RESULTS, MAX_POI_RESULTS = 40, 30
local function boundedInsert(arr, cap, entry)
    local n = #arr
    if n >= cap and entry.d >= arr[n].d then return end
    local i = n
    while i >= 1 and arr[i].d > entry.d do i = i - 1 end
    local last = n + 1
    if last > cap then last = cap end
    for j = last, i + 2, -1 do arr[j] = arr[j - 1] end
    if i + 1 <= cap then arr[i + 1] = entry end
end
local TEXTS = {
    UI_MinidoracatMiniMap_SearchBasement = " (basement)",
    UI_MinidoracatMiniMap_SearchBasementKey = "basement",
    UI_MinidoracatMiniMap_SearchKindCoord = "Coord",
    UI_MinidoracatMiniMap_SearchKindStreet = "Street",
    UI_MinidoracatMiniMap_SearchKindPoi = "Place",
    Cat_food = "Food", Cat_gun = "Armory", UI_MinidoracatMiniMap_Parking = "Parking lot",
    UI_MinidoracatMiniMap_Pumps = "Gas pumps", UI_MinidoracatMiniMap_PumpCount = "Gas pumps: %1",
    UI_MinidoracatMiniMap_SearchModMapSource = "MOD map: %1", UI_MapA = "Localized Map A",
}
local function getText(k, arg)
    local text = (TEXTS[k] or k):gsub("%%1", function() return arg or "" end)
    return text
end
local function getTextOrNull(k) return TEXTS[k] end
local function getTextManager()
    return { MeasureStringX = function(_, _, s) return #s * 6 end }
end
local UIFont = { Small = 1 }
local string = string
local math = math
local function kindTag(kind) return getText("UI_MinidoracatMiniMap_SearchKind"
    .. (kind == "coord" and "Coord" or kind == "street" and "Street" or "Poi")) end
local function fmtDist(d) return tostring(math.floor(d)) .. "m" end
local function getActivatedMods()
    return { size = function() return 2 end, get = function(_, i) return i == 0 and "Enabled" or "Other" end }
end
local fixtureStreets = { { name = "Oak St", low = "oak st", originalLow = "original avenue", x = 100, y = 100 } }
local Core = { navStreetIndex = function() return fixtureStreets end, registeredPacks = { { owner = "Pack", entries = {
    { mapDir = "Map A", mapMod = "Enabled", nameKey = "UI_MapA" },
    { mapDir = "Map A", mapMod = "Enabled", nameKey = "UI_MapA", streetNames = {} },
    { mapDir = "Map B", mapMod = "Enabled", nameKey = "UI_Missing" },
    { mapDir = "Disabled", mapMod = "Off" },
    { mapDir = "Unowned" },
    { mapDir = "Variant", mapMod = "Off", nameKey = "UI_Missing" },
    { mapDir = "Variant", mapMod = "Enabled", nameKey = "UI_MapA" },
    { mapDir = "Ambiguous", mapMod = "Enabled", nameKey = "UI_MapA" },
    { mapDir = "Ambiguous", mapMod = "Other", nameKey = "UI_Missing" },
    { mapDir = "Ambiguous", mapMod = "Enabled", nameKey = "UI_MapA" },
    { mapDir = "Same mod", mapMod = "Enabled", nameKey = "UI_MapA" },
    { mapDir = "Same mod", mapMod = "Enabled", nameKey = "UI_Missing" },
} } } }
MinidoracatMiniMapPOICategories = { CATEGORIES = {
    food = { nameKey = "Cat_food" },
    gun = { nameKey = "Cat_gun" },
} }
MinidoracatMiniMapPOIData = {
    { cat = "food", rn = 1, r = { { x = 10, y = 10, w = 4, h = 4 } }, u = 1 },
    { cat = "food", rn = 1, r = { { x = 50, y = 50, w = 4, h = 4 } } },
    { cat = "gun", rn = 1, r = { { x = 90, y = 90, w = 4, h = 4 } }, u = 1 },
}
-- 停車場：只有 i == 1 的區帶圖標與搜尋結果；落點＝b 的中心。近的非 i 區、外框缺寬高的區不得出現，35 座停車場只列 30 座
local fixtureParking = {
    { rn = 1, r = {}, b = { x = 100, y = 0, w = 10, h = 10 }, i = 1 },
    { rn = 1, r = {}, b = { x = 1, y = 1, w = 2, h = 2 } },
    { rn = 1, r = {}, b = { x = 0, y = 0 }, i = 1 },
    { rn = 1, r = {}, b = { x = 20, y = 0, w = 10, h = 10 }, i = 1 },
}
for k = 1, 33 do fixtureParking[#fixtureParking + 1] = { rn = 1, r = {}, b = { x = 1000 + k, y = 0, w = 2, h = 2 }, i = 1 } end
fixtureParking.count = #fixtureParking
-- 加油機：每一處都列，標籤帶台數，落點＝b 的中心（形狀在合併時驗過），35 處只列 30 處
local fixturePumps = {
    { n = 1, r = {}, b = { x = 200, y = 0, w = 2, h = 2 } },
    { n = 4, r = {}, b = { x = 40, y = 0, w = 4, h = 2 } },
}
for k = 1, 33 do fixturePumps[#fixturePumps + 1] = { n = 1, r = {}, b = { x = 2000 + k, y = 0, w = 2, h = 2 } } end
fixturePumps.count = #fixturePumps
MinidoracatMiniMapResources = { minimapEntries = function() return MinidoracatMiniMapPOIData end,
    parkingEntries = function() return fixtureParking end, pumpEntries = function() return fixturePumps end }
]]
    local chunk3 = assert((loadstring or load)(prelude .. "Core.SearchUI = {}\n" .. merger .. "\n"
        .. sourceHints .. "\n" .. finalizer .. "\n" .. seg3
        .. "\nreturn doSearch, function(items) fixtureStreets = items end, Core", "search-dosearch"))
    local doSearch, setStreets, SCore = chunk3()
    local navFile = assert(io.open((mainPath:gsub("_Search%.lua$", "_NavRoute.lua")), "rb"))
    local navCore = assert((loadstring or load)(assert(navFile:read("*a"):gsub("\r\n", "\n"):match(
        "%-%- test:navroute%-core:start\n(.-)\n%-%- test:navroute%-core:end")) .. "\nreturn NavCore", "nav-core"))()
    navFile:close()
    -- 「basement」前綴：地下條目全類別命中（2 筆 u=1），label 帶後綴
    local r = doSearch("base", 0, 0)
    eq(#r, 2, "basement 前綴：恰 2 筆地下條目")
    eq(r[1].label, "Food (basement)", "地下 label 帶類別名＋後綴")
    eq(r[2].label, "Armory (basement)", "第二筆同語義")
    -- 類別名命中：food 兩筆（含地下、地下帶後綴）
    r = doSearch("food", 0, 0)
    eq(#r, 2, "類別命中：food 全部條目")
    eq(r[1].label, "Food (basement)", "近的地下 food 帶後綴")
    eq(r[2].label, "Food", "地上 food 無後綴")
    -- 短 query／非前綴子串：不得誤觸 baseHit（三 lane 抓出的 st/b 誤觸回歸鎖）
    eq(#doSearch("b", 0, 0), 0, "單字元不觸發 baseHit")
    eq(#doSearch("st", 0, 0), 1, "st 只命中街名（Oak St），不灑地下條目")
    eq(doSearch("st", 0, 0)[1].kind, "street", "st 命中的是街道")
    -- 用 sem 而不是 as：as 也是加油機譯名 "Gas pumps" 的子字串（類別、停車場、加油機都是子字串比對）
    eq(#doSearch("sem", 0, 0), 0, "中段子串 sem 不觸發（前綴語義）")
    eq(#doSearch("(", 0, 0), 0, "括號不觸發（匹配鍵無標點）")
    -- 房間資料版：搜尋讀地圖上同一份建築清單（Core.poiRoomBuildings），落點＝該類最大房間中心；
    -- 一筆多類各自一個結果，地下後綴看該類的落點；烘焙資料不再出現
    SCore.poiSource = function() return "rooms" end
    SCore.poiRoomBuildings = function() return {
        { cats = { food = true, gun = true }, anchors = {
            food = { x = 200, y = 200, w = 2, h = 2, basement = false },
            gun = { x = 210, y = 200, w = 4, h = 2, basement = true } } },
    }, 1 end
    r = doSearch("food", 0, 0)
    eq(#r, 1, "房間資料版：只列建築清單裡的 food，烘焙的兩筆不出現")
    eq(r[1].label, "Food", "房間資料版：地上落點不帶後綴")
    eq(r[1].x, 201, "房間資料版：落點 X＝該類最大房間中心")
    eq(r[1].y, 201, "房間資料版：落點 Y＝該類最大房間中心")
    r = doSearch("base", 0, 0)
    eq(#r, 1, "房間資料版地下關鍵字：只命中落點在地下的類別")
    eq(r[1].label, "Armory (basement)", "房間資料版：同一筆的另一類照自己的落點判地下")
    eq(r[1].x, 212, "房間資料版：多類建築的第二類用自己的落點")
    SCore.poiRoomBuildings = function() return nil, 0 end
    eq(#doSearch("food", 0, 0), 0, "房間資料版還沒掃完：沒有資源點結果")
    SCore.poiSource = function() return "minimap" end
    eq(#doSearch("food", 0, 0), 2, "切回小地圖資源版：照烘焙資料")
    -- 去過／已清空篩選（_ClearedUI.lua clearedSearchState；烘焙資料沒有 b 時外框用最大房間）：
    -- 預設藏已清空並計數、切成顯示時帶狀態字與灰點、只看沒去過的另藏自己有標記的；沒有篩選表＝舊行為
    SCore.CLEARED_DOT = { r = 0.5, g = 0.5, b = 0.5 }
    SCore.clearedSearchState = function(pn, box)
        eq(pn, 2, "篩選查的是這個視窗的玩家")
        if box.x == 10 and box.w == 4 then return "cleared", 2, true end
        if box.x == 50 then return "visited", 1, true end
        return nil, nil, false
    end
    local filter = { hc = 0, hv = 0 }
    r = doSearch("food", 0, 0, 2, filter)
    eq(#r, 1, "已清空預設不列")
    eq(filter.hc, 1, "藏掉的已清空有計數")
    eq(r[1].sourceHint, "visited", "去過的帶狀態字")
    eq(r[1].bw, 4, "結果帶建築外框（動作選單標記用）")
    filter = { showCleared = true, hc = 0, hv = 0 }
    r = doSearch("food", 0, 0, 2, filter)
    eq(#r, 2, "切成顯示已清空")
    eq(r[1].dot, SCore.CLEARED_DOT, "已清空那一列圓點變灰")
    filter = { unvisited = true, hc = 0, hv = 0 }
    eq(#doSearch("food", 0, 0, 2, filter), 0, "只看沒去過的")
    eq(filter.hc + filter.hv, 2, "兩種藏法各自計數")
    r = doSearch("food", 0, 0)
    eq(#r, 2, "沒有篩選表＝舊行為")
    eq(r[1].sourceHint, nil, "沒有篩選表不帶狀態字")
    SCore.clearedSearchState = nil
    SCore.poiSource, SCore.poiRoomBuildings = nil, nil
    local byOriginal, byDisplay = doSearch("original avenue", 0, 0), doSearch("oak", 0, 0)
    eq(#byOriginal, 1, "原名命中同一條即時道路")
    eq(byOriginal[1].label, byDisplay[1].label, "原名與譯名搜尋顯示同一結果")
    eq(byOriginal[1].x, byDisplay[1].x, "原名搜尋沿用即時道路 X")
    eq(byOriginal[1].y, byDisplay[1].y, "原名搜尋沿用即時道路 Y")
    local item = { name = "Oak St", low = "oak st", originalLow = "original avenue", x = 123, y = 456 }
    for _, dir in ipairs({ "Muldraugh, KY", "Riverside, KY", "Unknown", "Disabled", "Unowned", "Ambiguous" }) do
        item.sourceDir = dir; setStreets({ item })
        eq(doSearch("oak", 0, 0)[1].sourceHint, nil, "不可把原版、翻譯載體、未知或未啟用來源標成 MOD")
    end
    item.sourceDir = "Map A"; setStreets({ item })
    local modResult = doSearch("oak", 0, 0)[1]
    eq(modResult.sourceHint, "MOD map: Localized Map A", "沒有街名翻譯表的 MOD 也能識別來源")
    eq(doSearch("original avenue", 0, 0)[1].sourceHint, modResult.sourceHint, "原名搜尋保留相同來源提示")
    eq(modResult.x, 123, "來源提示不改導航 X"); eq(modResult.y, 456, "來源提示不改導航 Y")
    item.sourceDir = "Map B"
    eq(doSearch("oak", 0, 0)[1].sourceHint, "MOD map: Map B", "地圖名稱缺譯時使用原始目錄名")
    item.sourceDir = "vARIANT"
    eq(doSearch("oak", 0, 0)[1].sourceHint, "MOD map: Localized Map A", "只標示已啟用 variant，目錄比對不分大小寫")
    item.sourceDir = "Same mod"
    eq(doSearch("oak", 0, 0)[1].sourceHint, "MOD map: Same mod", "同來源譯名有歧義時退目錄名，不任選譯名")

    MinidoracatMiniMapStreetNames = { { n = "Bank Road", l = "bank road", x = 10, y = 10 } }
    setStreets({
        { name = "Localized Bank", low = "localized bank", originalLow = "bank road",
          sourceDir = "Muldraugh, KY", x = 100, y = 100 },
        { name = "Localized Bank", low = "localized bank", originalLow = "bank road",
          sourceDir = "Muldraugh, KY", x = 200, y = 100 },
    })
    local originalResults = doSearch("bank road", 0, 0)
    local translatedResults = doSearch("localized bank", 0, 0)
    -- 同名同來源的街合併成一列（2026-12-12 定案）：最近一段當落點，其餘段留在 segs 供「選擇路段」
    eq(#originalResults, 1, "純文字原名搜尋不重加過期的烘焙座標，同名真街道合併成一列")
    eq(#translatedResults, 1, "譯名的同名街道合併成一列")
    eq(#translatedResults[1].segs, 2, "合併列保留兩段")
    eq(translatedResults[1].x, 100, "合併列的落點是最近一段")
    eq(translatedResults[1].segs[2].x, 200, "較遠的段排在後面")
    eq(translatedResults[1].label, "Localized Bank", "導航名稱不帶段數")
    eq(translatedResults[1].display, "Localized BankUI_MinidoracatMiniMap_SearchSegCount", "顯示名帶段數")
    eq(translatedResults[1].right, "141m", "右欄只放距離")
    eq(originalResults[1].x, translatedResults[1].x, "原名與譯名使用相同即時錨點")
    eq(originalResults[1].label, translatedResults[1].label, "原名與譯名使用相同顯示名")
    eq(#originalResults[1].segs, 2, "原名搜尋同樣保留兩段")
    -- 同名但來源地圖不同：不合併（各自是不同地圖上的街）
    setStreets({
        { name = "Twin Road", low = "twin road", sourceDir = "Muldraugh, KY", x = 10, y = 0 },
        { name = "Twin Road", low = "twin road", sourceDir = "Map A", x = 20, y = 0 },
        { name = "Twin Road", low = "twin road", sourceDir = "Muldraugh, KY", x = 30, y = 0 },
    })
    local twins = doSearch("twin", 0, 0)
    eq(#twins, 2, "同名不同來源各一列")
    eq(#twins[1].segs, 2, "同來源的兩段合在最近那列")
    eq(#twins[2].segs, 1, "單段列只有自己一段")
    eq(twins[2].display, nil, "單段列不標段數")
    -- 合併在上限之前：同名多段不擠掉別的街（每條 3 段 × 30 條＝90 段，超過舊上限 40）
    local many = {}
    for i = 1, 30 do
        for k = 1, 3 do
            many[#many + 1] = { name = "Lane " .. i, low = "lane " .. i, x = i * 10 + k, y = 0 }
        end
    end
    setStreets(many)
    local lanes = doSearch("lane", 0, 0)
    eq(#lanes, 30, "30 條街各一列，多段不佔名額")
    eq(#lanes[30].segs, 3, "最遠那條也收齊三段")
    -- 驗收 S1-6：50 段同名＋1 條較遠的別名，別名仍在清單、同名只佔一列
    local crowd = {}
    for i = 1, 50 do crowd[i] = { name = "Main St", low = "main st", x = i, y = 0 } end
    crowd[51] = { name = "Main Street Ext", low = "main street ext", x = 900, y = 0 }
    setStreets(crowd)
    local mains = doSearch("main", 0, 0)
    eq(#mains, 2, "50 段同名合成一列，別名不被擠掉")
    eq(#mains[1].segs, 50, "同名 50 段都收在那一列")
    eq(mains[2].label, "Main Street Ext", "別名在第二列")
    setStreets({ { name = "Mod Bank", low = "mod bank", originalLow = "bank road",
        sourceDir = "Map A", x = 300, y = 100 } })
    eq(#doSearch("bank road", 0, 0), 2, "其他地圖同名原名不得擋掉舊式漢化的英文補充")
    local crowded = {}
    for i = 1, 40 do
        crowded[i] = { name = "Other Road " .. i, low = "other road " .. i, x = i, y = 0 }
    end
    crowded[41] = { name = "Localized Bank", low = "localized bank", originalLow = "bank road",
        sourceDir = "Muldraugh, KY", x = 1000, y = 1000 }
    setStreets(crowded)
    local limited = doSearch("road", 0, 0)
    eq(limited[#limited].x, 40, "即時原名被上限剪枝時，較近的過期烘焙座標仍不得插隊")
    -- 英文客戶端（名稱沒翻譯：originalLow＝nil、low 就是原名）：RoadPatch 把整條官方街換成同名人工線、
    -- 或移除首段後，即時錨點離官方首點 2–2222 格（Fiddler's Trail 8343,12325 對 8343,12323），
    -- 烘焙表的舊首點不得再出現成第二列。
    MinidoracatMiniMapStreetNames = {
        { n = "Fiddler's Trail", l = "fiddler's trail", x = 8343, y = 12323 },
        { n = "Walker Road", l = "walker road", x = 10674, y = 9438 },
        { n = "Bank Road", l = "bank road", x = 10, y = 10 },
        { n = "Bank Road", l = "bank road", x = 5000, y = 10 },
        { n = "Northern Railroad (Muldraugh - Doe Valley)", l = "northern railroad (muldraugh - doe valley)",
          x = 12664, y = 4476 },
    }
    setStreets({
        { name = "Fiddler's Trail", low = "fiddler's trail", sourceDir = "Muldraugh, KY", x = 8343, y = 12325 },
        { name = "Walker Road", low = "walker road", sourceDir = "Muldraugh, KY", x = 10761, y = 9438.5 },
        { name = "Bank Road", low = "bank road", sourceDir = "Muldraugh, KY", x = 10, y = 10 },
        { name = "Bank Road", low = "bank road", sourceDir = "Muldraugh, KY", x = 5000, y = 10 },
    })
    local fid = doSearch("fiddler", 0, 0)
    eq(#fid, 1, "英文客戶端：同名人工線接手後，烘焙舊首點不重複列出")
    eq(fid[1].y, 12325, "英文客戶端：留下的是即時錨點（新線起點）")
    local walker = doSearch("walker", 0, 0)
    eq(#walker, 1, "英文客戶端：首段移除、錨點移到 87 格外，烘焙舊首點不重複列出")
    eq(walker[1].x, 10761, "英文客戶端：Walker Road 用即時錨點")
    local banks = doSearch("bank road", 0, 0)
    eq(#banks, 1, "英文客戶端：相隔 4990 格的兩條同名街合併成一列")
    eq(banks[1].segs[1].x + banks[1].segs[2].x, 5010, "英文客戶端：兩段都用各自的即時錨點")
    eq(#doSearch("northern railroad", 0, 0), 1, "即時索引不收的鐵路仍由烘焙表提供")
    -- 非官方來源同名不擋（沿用上方舊式漢化的規則）；名稱有翻譯的客戶端仍以 originalLow 判斷。
    setStreets({ { name = "Walker Road", low = "walker road", sourceDir = "Map A", x = 300, y = 100 } })
    eq(#doSearch("walker", 0, 0), 2, "英文客戶端：其他地圖同名不得擋掉官方英文補充")
    setStreets({ { name = "沃克路", low = "沃克路", originalLow = "walker road",
        sourceDir = "Muldraugh, KY", x = 10761, y = 9438.5 } })
    local zh = doSearch("walker", 0, 0)
    eq(#zh, 1, "譯名客戶端：原名搜尋仍只列即時道路")
    eq(zh[1].label, "沃克路", "譯名客戶端：顯示譯名、用即時錨點")
    eq(#doSearch("沃克", 0, 0), 1, "譯名客戶端：譯名搜尋不受影響")
    -- 地圖擴充包藏掉整條原版路（即時索引沒有它）：烘焙表不得把它補回來；矩形外的照補
    MinidoracatMiniMapStreetNames = {
        { n = "Gone Lane", l = "gone lane", x = 8350, y = 12020 }, { n = "Gone Street", l = "gone street", x = 8400, y = 12020 },
    }
    setStreets({})
    SCore.NavRouteCore = navCore
    SCore.hiddenRoadsFor = function() return { { 8340, 12000, 8400, 12125 } } end
    local gone = doSearch("gone", 0, 0)
    eq(#gone, 1, "藏掉的路不從烘焙表回來")
    eq(gone[1].x, 8400, "矩形右邊界不含在內")
    SCore.hiddenRoadsFor = function() return nil end
    eq(#doSearch("gone", 0, 0), 2, "沒有要藏的路時照舊")
    MinidoracatMiniMapStreetNames = nil
    setStreets({})
    local park = doSearch("PARK", 0, 0)
    eq(#park, 30, "停車場：命中譯名子字串（不分大小寫），列到 MAX_POI_RESULTS 為止")
    eq(park[1].x, 25, "停車場：最近的排第一，落點＝b 的中心 X")
    eq(park[1].y, 5, "停車場：落點＝b 的中心 Y")
    eq(park[2].x, 105, "停車場：第二近；沒有 i 的區、外框缺寬高的區不列")
    eq(park[1].label, "Parking lot", "停車場：結果名稱＝停車場譯名")
    eq(park[1].kind, "poi", "停車場：結果類型同資源點")
    eq(park[30].x, 1029, "停車場：超出上限的遠處停車場被剪掉")
    eq(#doSearch("garage", 0, 0), 0, "停車場：查詢字不在譯名裡就不列")
    local pump = doSearch("GAS P", 0, 0)
    eq(#pump, 30, "加油機：命中譯名子字串（不分大小寫），列到 MAX_POI_RESULTS 為止")
    eq(pump[1].x, 42, "加油機：最近的排第一，落點＝b 的中心 X")
    eq(pump[1].y, 1, "加油機：落點＝b 的中心 Y")
    eq(pump[1].label, "Gas pumps: 4", "加油機：結果名稱帶台數")
    eq(pump[1].kind, "poi", "加油機：結果類型同資源點")
    eq(pump[2].x, 201, "加油機：第二近")
    eq(pump[30].x, 2029, "加油機：超出上限的遠處被剪掉")
    eq(#doSearch("PARK", 0, 0), 30, "加油機：停車場搜尋不混進加油機")
end

-- 完整搜尋模組：資料故障不能冒充查無命中，恢復提示也不能被當作導航座標。
do
    local prelude = [[
local state, streetIndex = "ready", {}
local targetX, targetY = 900, 900
local player = { getX = function() return 0 end, getY = function() return 0 end }
local MinidoracatMiniMapCore = {
    ready = true,
    navEngineState = function() return state end,
    navStreetIndex = function() return streetIndex end,
    -- 新契約：navSetTarget 回 (ok, reason, detailKey)，UI 靠 ok 決定是否報錯
    navSetTarget = function(_, x, y) targetX, targetY = x, y; return true end,
}
local Events = {
    OnGameStart = { Add = function() end },
    OnGameBoot = { Add = function() end },
    OnKeyPressed = { Add = function() end },
}
local UIFont = { Small = 1 }
local function getSpecificPlayer() return player end
local function getTimestampMs() return 0 end
-- 視窗不在時的錯誤出口（winMessage 退原版 halo 壞訊息通道）
local HaloTextHelper = { addBadText = function() end }
local function getText(key)
    if key == "Cat_food" then return "Food" end
    return key
end
local function getTextManager()
    return { MeasureStringX = function(_, _, text) return #text * 6 end }
end
local MinidoracatMiniMapPOICategories = { CATEGORIES = { food = { nameKey = "Cat_food" } } }
local MinidoracatMiniMapPOIData = { { cat = "food", rn = 1, r = { { x = 10, y = 20, w = 4, h = 4 } } } }
local MinidoracatMiniMapResources = { minimapEntries = function() return MinidoracatMiniMapPOIData end,
    parkingEntries = function() return { count = 0 } end, pumpEntries = function() return { count = 0 } end }
]]
    local suffix = [[
return {
    refresh = winRefresh, setTarget = winSetTarget, S = MinidoracatMiniMapCore.SearchUI,
    setState = function(value, index) state, streetIndex = value, index end,
    target = function() return targetX, targetY end,
}
]]
    local ui = assert((loadstring or load)(prelude .. source .. "\n" .. suffix, "search-refresh"))()
    local text = "missing street"
    local win = {
        playerNum = 0, entry = { getInternalText = function() return text end },
        list = { items = {}, selected = 1 }, chips = {},
    }
    -- 停用鈕一律走 Core.SearchUI.setEnabled（只換色表參考）；原版 setEnable 會就地改色表，呼叫就是回歸
    for _, name in ipairs({ "navBtn", "gotoBtn", "addBtn", "insertBtn", "priorityBtn" }) do
        win[name] = { setTitle = function(self, t) self.title = t end,
            setEnable = function() error("不得呼叫原版 ISButton:setEnable") end }
    end
    function win.list:clear() self.items = {}; self.selected = 1 end
    function win.list:addItem(label, item, tooltip)
        local row = { text = label, item = item, tooltip = tooltip }
        self.items[#self.items + 1] = row
        return row
    end
    ui.refresh(win, false)
    eq(win.navBtn.title, "UI_MinidoracatMiniMap_SetTarget", "沒有待前往站：主按鈕是設定導航目標")
    local noMatch = win.list.items[1].text
    ui.setState("failed", nil)
    ui.refresh(win, false)
    local failedMessage = win.list.items[1].text
    assert(failedMessage ~= noMatch, "街道載入失敗不得顯示成查無命中")
    for i = 1, #win.list.items do
        win.list.selected = i
        ui.setTarget(win)
        local tx, ty = ui.target()
        eq(tx, 900, "故障與恢復提示不得改導航 X")
        eq(ty, 900, "故障與恢復提示不得改導航 Y")
    end
    ui.setState("nodata", nil)
    ui.refresh(win, false)
    local unavailable = win.list.items[1].text
    assert(unavailable ~= noMatch and unavailable ~= failedMessage, "缺資料須與查無命中、載入故障分開")
    ui.setState("extracting", nil)
    ui.refresh(win, false)
    assert(win.list.items[1].text ~= unavailable, "同查詢開始載入時須更新缺資料提示")
    ui.setState("building", {})
    ui.refresh(win, false)
    eq(win.list.items[1].text, noMatch, "街名索引已就緒，不等路網建圖即可查無命中")
    ui.setState("failed", {})
    ui.refresh(win, false)
    eq(win.list.items[1].text, noMatch, "路網建圖失敗不得冒充已就緒街名索引故障")
    ui.setState("failed", { { name = "Missing Street", low = "missing street", x = 40, y = 60 } })
    ui.refresh(win, true)
    ui.setTarget(win)
    local tx, ty = ui.target()
    eq(tx, 40, "路網失敗後有效街名結果仍可設導航 X")
    eq(ty, 60, "路網失敗後有效街名結果仍可設導航 Y")
    eq(win.navBtn.enable, true, "選到地點：主按鈕可按")
    assert(win.navBtn.borderColor ~= ui.S.OFF_BORDER, "可按時不是停用灰框")
    ui.setState("failed", nil)
    text = "Food"
    ui.refresh(win, false)
    ui.setTarget(win)
    tx, ty = ui.target()
    eq(tx, 12, "街道資料故障不妨礙設施搜尋 X")
    eq(ty, 22, "街道資料故障不妨礙設施搜尋 Y")
    text = "12895,3499"
    ui.refresh(win, false)
    ui.setTarget(win)
    tx, ty = ui.target()
    eq(tx, 12895, "街道資料故障不妨礙座標搜尋 X")
    eq(ty, 3499, "街道資料故障不妨礙座標搜尋 Y")
    text = ""
    ui.refresh(win, false)
    assert(win.list.items[1].item.kind == "info", "空白搜尋只提供不可選取的說明")
    eq(win.navBtn.enable, false, "只有說明列：主按鈕停用")
    eq(win.navBtn.borderColor, ui.S.OFF_BORDER, "停用換成灰框")
    ui.setTarget(win)
    tx, ty = ui.target()
    eq(tx, 12895, "空白說明不得改導航 X")
    eq(ty, 3499, "空白說明不得改導航 Y")
end

-- 結果合併：收藏置頂（2026-10-21 裁定），其餘整體依距離排序，chip 篩類型
do
    local S = assert(source:match("(Core%.SearchUI%.mergeResults = function.-\nend)\n"))
    local merge = assert((loadstring or load)("local Core = { SearchUI = {} }\n" .. S
        .. "\nreturn Core.SearchUI.mergeResults", "merge-results"))()
    local function fresh()
        return { { kind = "place", d = 900 } }, { { kind = "street", d = 50 }, { kind = "poi", d = 10 },
            { kind = "coord", d = 30 } }
    end
    local r = merge(fresh())
    eq(r[1].kind, "place", "收藏仍排最前")
    eq(r[2].d, 10, "其餘依距離：最近的設施先")
    eq(r[3].d, 30, "其餘依距離：座標第二")
    eq(r[4].d, 50, "其餘依距離：街道最後")
    local places, found = fresh()
    r = merge(places, found, "street")
    eq(#r, 1, "chip 篩類型：只留街道")
    eq(r[1].kind, "street", "chip 篩類型：留下的是街道")
    places, found = fresh()
    r = merge(places, found, "place")
    eq(#r, 1, "chip 篩收藏：只留收藏")
end

-- 道路頁右欄（roadMeta）：錄的路逐段量，路面取段數最多的（同數取先出現的）、路寬寫範圍、長度照各段加總；
-- 停用的路不寫分享旗；收到的路作者寫最前；草稿還沒有路寬路面時只寫長度
do
    local metaSeg = assert(source:match("(local function roadMeta.-\nend)\n"), "找不到 roadMeta 區段")
    local helpers = assert(source:match("(local function dist2.-\nend)\n")) .. "\n"
        .. assert(source:match("(local function fmtDist.-\nend)\n"))
    local chunk4 = assert((loadstring or load)(helpers .. [[

local function getText(k, a, b)
    local s = k:gsub("^UI_MinidoracatMiniMap_", "")
    if k == "UI_MinidoracatMiniMap_RoadSep" then return " / " end
    if a then s = s .. "|" .. a end
    if b then s = s .. "|" .. b end
    return s
end
]] .. metaSeg .. "\nreturn roadMeta", "road-meta"))
    local roadMeta = chunk4()
    eq(roadMeta({ pts = { 0, 0, 300, 400, 300, 900, 300, 1000 }, segWidth = { 3, 5, 4 },
            segSurface = { "dirt", "gravel", "gravel" }, share = { faction = true, safehouse = true } }),
        "RoadSurface_gravel RoadWidthRange|3|5 / 1.1km / RoadShareFactionMark / RoadShareSafehouseMark",
        "段數最多的路面、路寬範圍、各段加總長度、兩種分享旗")
    eq(roadMeta({ pts = { 0, 0, 0, 10, 0, 20 }, segWidth = { 4, 4 }, segSurface = { "dirt", "gravel" } }),
        "RoadSurface_dirt RoadWidth|4 / 20m", "同數取先出現的路面；路寬一致寫單值")
    eq(roadMeta({ pts = { 0, 0, 0, 10 }, segWidth = { 4 }, segSurface = { "dirt" },
            share = { faction = true } }, true),
        "RoadNavOffMark / RoadSurface_dirt RoadWidth|4 / 10m", "停用的路寫不用於導航、不寫分享旗")
    eq(roadMeta({ author = "Alice", overBudget = true, pts = { 0, 0, 0, 10 }, segWidth = { 6 } }),
        "Alice / RoadOverBudget / RoadSurface_unknown RoadWidth|6 / 10m", "作者最前；沒有路面寫路面不明")
    eq(roadMeta({ pts = { 0, 0, 0, 300 } }), "300m", "草稿沒有路寬路面：只寫長度")
end

print("test_search_logic: 全數通過")
